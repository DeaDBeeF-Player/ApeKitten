/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The search field in the Help menu which ApeKitten draws (_CRModernMenuSearch.h, _CRModernMenuController.h): in which menu
 * it is, the focus, the results while typing, choosing and performing one, emptying and closing, the size of the menu, and
 * the shortcut. The events are those of GTK, the clock is the test's. Suite "modernfield". Without popup windows only that
 * the shortcut does nothing.
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "test_harness.h"
#include "render_view.h"
#import "../ApeKitten/AppKit/_CRAppKitInternal.h"
#import "../ApeKitten/AppKit/_CRMenus.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuController.h"
#import "../ApeKitten/AppKit/_CRModernMenuMetrics.h"
#import "../ApeKitten/AppKit/_CRModernMenuSearch.h"

static void pump(void) {
    for (int i = 0; i < 20; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

/* --- The program --- */

static NSMutableArray<NSString *> *g_told;

@interface CRFieldTestTarget : NSObject <NSMenuDelegate>
@property (nonatomic, copy) void (^onUpdate)(NSMenu *menu);
@end
@implementation CRFieldTestTarget
- (void)act:(NSMenuItem *)sender {
    [g_told addObject:[@"do " stringByAppendingString:sender.title]];
    if ([_CRPopupSession currentSession]) [g_told addObject:@"(a session is open)"];
}
- (BOOL)validateMenuItem:(NSMenuItem *)item { return ![item.title isEqualToString:@"Xylo off"]; }
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [g_told addObject:[@"update " stringByAppendingString:menu.title]];
    if (self.onUpdate) self.onUpdate(menu);
}
- (void)menuWillOpen:(NSMenu *)menu { [g_told addObject:[@"open " stringByAppendingString:menu.title]]; }
- (void)menuDidClose:(NSMenu *)menu { [g_told addObject:[@"close " stringByAppendingString:menu.title]]; }
@end

typedef struct {
    NSWindow *window;
    NSMenu *file, *deep, *edit, *help;
    CRFieldTestTarget *target;
} Program;

static NSTimeInterval test_clock(void) { return 100.0; }

static NSMenuItem *add(NSMenu *menu, NSString *title, id target) {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(act:) keyEquivalent:@""];
    item.target = target;
    return item;
}

static NSMenu *add_menu(NSMenu *menu, NSString *title, id delegate) {
    NSMenuItem *item = [menu addItemWithTitle:title action:NULL keyEquivalent:@""];
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
    submenu.delegate = delegate;
    item.submenu = submenu;
    return submenu;
}

/* File: New, Quartz > (Inner, Other), Xylo off;  Edit: Copy, Quick;  Help: Contents, -, About */
static Program make_program(BOOL modern) {
    render_prepare_colours();
    g_told = [NSMutableArray array];
    _CRModernMenuResetForTests(modern ? -1 : 0);
    CRSetModernMenusEnabled(YES);
    _CRModernMenuClock = test_clock;
    Program p;
    p.target = [[CRFieldTestTarget alloc] init];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    p.file = add_menu(main, @"File", p.target);
    add(p.file, @"New", p.target);
    p.deep = add_menu(p.file, @"Quartz", p.target);
    add(p.deep, @"Inner", p.target);
    add(p.deep, @"Other", p.target);
    add(p.file, @"Xylo off", p.target);
    p.edit = add_menu(main, @"Edit", p.target);
    add(p.edit, @"Copy", p.target);
    add(p.edit, @"Quick", p.target);
    p.help = add_menu(main, @"Help", p.target);
    add(p.help, @"Contents", p.target);
    [p.help addItem:[NSMenuItem separatorItem]];
    add(p.help, @"About", p.target);
    NSApp.mainMenu = main;
    NSApp.helpMenu = p.help;
    p.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 200)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                     NSWindowStyleMaskResizable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    p.window.releasedWhenClosed = NO;
    /* near the upper edge of the screen: below the bar is room for all results */
    [p.window setFrameTopLeftPoint:NSMakePoint(100, NSMaxY(NSScreen.mainScreen.frame) - 40)];
    render_make_key(p.window);
    pump();
    [g_told removeAllObjects];
    return p;
}

static void end_program(Program p) {
    p.target.onUpdate = nil;
    [p.window close];
    NSApp.helpMenu = nil;
    NSApp.mainMenu = nil;
    pump();
    _CRModernMenuClock = NULL;
    _CRModernMenuResetForTests(-1);
}

/* Control+Shift and the key of "/" on a US keyboard, which types keyval */
static BOOL slash_key(Program p, guint keyval) {
    return _cr_gtk_test_window_key([p.window _gtkWindowWidget], keyval, 61, GDK_CONTROL_MASK | GDK_SHIFT_MASK);
}

static void test_field_switched_off(void) {
    Program p = make_program(NO);
    slash_key(p, GDK_KEY_question);
    ASSERT_TRUE([p.window _modernMenu] == nil && [_CRPopupSession currentSession] == nil);
    ASSERT_EQ((int)p.help.itemArray.count, 3);
    end_program(p);
}

static void test_field_which_key_it_is(void) {
    const NSEventModifierFlags control = NSEventModifierFlagControl, shift = NSEventModifierFlagShift;
    ASSERT_TRUE(_CRModernMenuIsSearchKey('?', 0, control | shift));
    ASSERT_TRUE(_CRModernMenuIsSearchKey('/', 0, control | shift));
    ASSERT_TRUE(!_CRModernMenuIsSearchKey('/', 0, control));
    ASSERT_TRUE(!_CRModernMenuIsSearchKey('?', 0, shift));
    ASSERT_TRUE(!_CRModernMenuIsSearchKey('?', 0, control | shift | NSEventModifierFlagOption));
    ASSERT_TRUE(!_CRModernMenuIsSearchKey('.', 60, control | shift));
}

#if CR_GTK == 3

static _CRModernMenuController *menu_of(Program p) { return [p.window _modernMenu]; }
static int open_menus(Program p) { return (int)menu_of(p).menuViews.count; }
static _CRModernMenuView *view_of(Program p) { return menu_of(p).menuViews.firstObject; }
static NSTextField *field_of(Program p) { return menu_of(p).search.bar.field; }

static BOOL logged(NSArray<NSString *> *wanted) {
    BOOL same = [g_told isEqual:wanted];
    if (!same) fprintf(stderr, "  got: %s\n", [g_told componentsJoinedByString:@", "].UTF8String);
    [g_told removeAllObjects];
    return same;
}

/* What the menu shows below the field, the rows separated by "|" */
static BOOL shows(Program p, NSString *wanted) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSArray<_CRModernMenuRow *> *rows = view_of(p).menuLayout.rows;
    if (rows.count == 0 || rows[0].view != menu_of(p).search.bar || !rows[0].view) return NO;
    for (NSUInteger i = 1; i < rows.count; i++) {
        if (rows[i].kind == _CRModernMenuRowView) continue; /* (free space) */
        [titles addObject:rows[i].kind == _CRModernMenuRowSeparator ? @"-" : rows[i].title];
    }
    NSString *shown = [titles componentsJoinedByString:@"|"];
    BOOL same = [shown isEqualToString:wanted];
    if (!same) fprintf(stderr, "  shows: %s\n", shown.UTF8String);
    return same;
}

/* --- The user --- */

static void click_at(NSView *view, NSPoint at) {
    GtkWidget *w = [view _gtkWidget];
    _cr_gtk_test_motion(w, at.x - 1, at.y, 0);
    _cr_gtk_test_motion(w, at.x, at.y, 0);
    _cr_gtk_test_press(w, at.x, at.y, 1, 1, 0);
    _cr_gtk_test_release(w, at.x, at.y, 1, 0);
}

static NSPoint middle(NSRect r) { return NSMakePoint(floor(NSMidX(r)), floor(NSMidY(r))); }

static void click_bar(Program p, int item) {
    _CRModernMenuBarView *bar = menu_of(p).bar;
    click_at(bar, middle(bar.barLayout.items[(NSUInteger)item].frame));
}

static void click_row(Program p, int level, int row) {
    _CRModernMenuView *view = menu_of(p).menuViews[(NSUInteger)level];
    click_at(view, middle([view rectOfRow:row]));
}

static void key(Program p, guint keyval) {
    _cr_gtk_test_window_key([p.window _gtkWindowWidget], keyval, 0, 0);
}

static void type(Program p, const char *text) {
    for (; *text; text++) key(p, (guint)(unsigned char)*text);
    pump();
}

static Program open_help(void) {
    Program p = make_program(YES);
    click_bar(p, 2);
    pump();
    return p;
}

/* --- The field --- */

static void test_field_is_in_the_help_menu_only(void) {
    Program p = make_program(YES);
    click_bar(p, 0);
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_TRUE(menu_of(p).search == nil);
    ASSERT_STR_EQ(view_of(p).menuLayout.rows[0].title.UTF8String, "New");
    click_bar(p, 0);
    click_bar(p, 2);
    ASSERT_TRUE(shows(p, @"Contents|-|About"));
    ASSERT_EQ((int)p.help.itemArray.count, 3); /* (the menu itself is as it was) */
    click_bar(p, 2);
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE(menu_of(p).search == nil);
    /* no Help menu, no field */
    NSApp.helpMenu = nil;
    click_bar(p, 2);
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_TRUE(menu_of(p).search == nil);
    end_program(p);
}

static void test_field_has_the_focus(void) {
    Program p = open_help(); /* with the pointer */
    ASSERT_TRUE(field_of(p) != nil);
    ASSERT_TRUE(field_of(p).window == view_of(p).window && field_of(p).window != nil);
    type(p, "qu");
    ASSERT_STR_EQ(field_of(p).stringValue.UTF8String, "qu");
    end_program(p);
}

/* While an input method composes, its text is in the field, but not yet the field's */
static void test_field_placeholder_and_input_method(void) {
    Program p = open_help();
    _CRModernMenuSearchBar *bar = menu_of(p).search.bar;
    ASSERT_STR_EQ(bar.shownPlaceholder.UTF8String, _CRMenuSearchPlaceholder().UTF8String);
    GtkWidget *entry = [field_of(p) _gtkWidget];
    ASSERT_TRUE(GTK_IS_ENTRY(entry));
    g_signal_emit_by_name(entry, "preedit-changed", "に");
    ASSERT_TRUE(bar.shownPlaceholder == nil);
    ASSERT_TRUE(shows(p, @"Contents|-|About"));
    /* Escape and the arrows are the input method's: the menu doesn't see them */
    key(p, GDK_KEY_Down);
    ASSERT_TRUE(view_of(p).focusedRow <= 0);
    ASSERT_EQ(open_menus(p), 1);
    g_signal_emit_by_name(entry, "preedit-changed", "");
    ASSERT_TRUE(bar.shownPlaceholder != nil);
    _cr_gtk_test_type_text(entry, "qui"); /* what it commits */
    pump();
    ASSERT_TRUE(shows(p, @"Quick"));
    ASSERT_TRUE(bar.shownPlaceholder == nil);
    end_program(p);
}

static void test_field_shows_results(void) {
    Program p = open_help();
    NSTextField *field = field_of(p);
    NSView *bar = menu_of(p).search.bar;
    [g_told removeAllObjects];
    type(p, "qu");
    ASSERT_TRUE(shows(p, @"Quartz|Quartz > Inner|Quartz > Other|Quick") || shows(p, @"Quartz|Quick"));
    _CRModernMenuRow *first = view_of(p).menuLayout.rows[1];
    ASSERT_TRUE(first.hasSubmenu);
    ASSERT_EQ((int)first.shownBoldRanges.count, 1);
    ASSERT_TRUE(NSEqualRanges(first.shownBoldRanges[0].rangeValue, NSMakeRange(0, 2)));
    type(p, "i");
    ASSERT_TRUE(shows(p, @"Quick"));
    key(p, GDK_KEY_BackSpace);
    key(p, GDK_KEY_BackSpace);
    key(p, GDK_KEY_BackSpace);
    pump();
    ASSERT_TRUE(shows(p, @"Contents|-|About"));
    type(p, "zzz");
    ASSERT_TRUE(shows(p, _CRMenuSearchNoResultsText()));
    ASSERT_TRUE(!view_of(p).menuLayout.rows[1].selectable);
    /* the field is the same one all the time */
    ASSERT_TRUE(field_of(p) == field && view_of(p).menuLayout.rows[0].view == bar);
    ASSERT_TRUE(logged(@[])); /* and no delegate was asked again */
    end_program(p);
}

static void test_field_the_index_is_made_before_the_menu_is_read(void) {
    Program p = make_program(YES);
    NSMenu *help = p.help, *edit = p.edit;
    __weak CRFieldTestTarget *target = p.target;
    /* the menu Edit changes the Help menu, as a program may that fills several menus at once */
    p.target.onUpdate = ^(NSMenu *menu) {
        if (menu == edit && help.itemArray.count == 3) add(help, @"Late", target);
    };
    click_bar(p, 2);
    ASSERT_TRUE(shows(p, @"Contents|-|About|Late"));
    NSUInteger file = 0, other = [g_told indexOfObject:@"update Edit"], own = [g_told indexOfObject:@"update Help"];
    for (NSString *line in g_told) file += [line isEqualToString:@"update File"];
    ASSERT_EQ((int)file, 1);
    ASSERT_TRUE(other != NSNotFound && own != NSNotFound && other < own);
    ASSERT_TRUE(own < [g_told indexOfObject:@"open Help"]);
    /* the next opening has an index of its own */
    click_bar(p, 2);
    add(p.edit, @"Zebra", p.target);
    pump();
    [g_told removeAllObjects];
    click_bar(p, 2);
    ASSERT_TRUE([g_told containsObject:@"update File"]);
    type(p, "zeb");
    ASSERT_TRUE(shows(p, @"Zebra"));
    end_program(p);
}

static void test_field_menu_changes_while_it_is_open(void) {
    Program p = open_help();
    type(p, "qui");
    add(p.help, @"Late", p.target);
    pump();
    ASSERT_TRUE(shows(p, @"Quick"));
    key(p, GDK_KEY_Escape);
    ASSERT_TRUE(shows(p, @"Contents|-|About|Late"));
    end_program(p);
}

/* --- Choosing --- */

static void test_field_return_performs_the_chosen_result(void) {
    Program p = open_help();
    type(p, "qui");
    [g_told removeAllObjects];
    key(p, GDK_KEY_Return); /* none is chosen */
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_TRUE(logged(@[]));
    key(p, GDK_KEY_Down);
    ASSERT_EQ((int)view_of(p).focusedRow, 1);
    key(p, GDK_KEY_Return);
    pump();
    ASSERT_EQ(open_menus(p), 0);
    /* (the menu Edit shows where the result is) */
    ASSERT_TRUE(logged(@[ @"update Edit", @"open Edit", @"close Edit", @"close Help", @"do Quick" ]));
    end_program(p);
}

static void test_field_arrows_and_typing(void) {
    Program p = open_help();
    type(p, "o");
    ASSERT_TRUE(shows(p, @"Quartz > Other|Xylo off"));
    key(p, GDK_KEY_Down);
    key(p, GDK_KEY_Down);
    ASSERT_EQ((int)view_of(p).focusedRow, 2);
    key(p, GDK_KEY_Up);
    key(p, GDK_KEY_Up);
    ASSERT_TRUE(view_of(p).focusedRow <= 0); /* in the field again */
    key(p, GDK_KEY_Down);
    type(p, "t"); /* goes into the field, and none is chosen then */
    ASSERT_STR_EQ(field_of(p).stringValue.UTF8String, "ot");
    ASSERT_TRUE(shows(p, @"Quartz > Other"));
    ASSERT_TRUE(view_of(p).focusedRow <= 0);
    /* the arrows to the side are the field's: the cursor moves */
    key(p, GDK_KEY_Left);
    type(p, "x");
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_STR_EQ(field_of(p).stringValue.UTF8String, "oxt");
    end_program(p);
}

static void test_field_click_performs(void) {
    Program p = open_help();
    type(p, "qui");
    [g_told removeAllObjects];
    click_row(p, 0, 1);
    pump();
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE(logged(@[ @"close Help", @"do Quick" ]));
    end_program(p);
}

static void test_field_disabled_result(void) {
    Program p = open_help();
    type(p, "xyl");
    ASSERT_TRUE(shows(p, @"Xylo off"));
    ASSERT_TRUE(!view_of(p).menuLayout.rows[1].enabled);
    [g_told removeAllObjects];
    key(p, GDK_KEY_Down);
    ASSERT_EQ((int)view_of(p).focusedRow, 1);
    key(p, GDK_KEY_Return);
    pump();
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE(logged(@[ @"update File", @"open File", @"close File", @"close Help" ]));
    end_program(p);
}

static void test_field_result_with_a_submenu(void) {
    Program p = open_help();
    type(p, "quar");
    key(p, GDK_KEY_Down);
    key(p, GDK_KEY_Return);
    pump();
    ASSERT_EQ(open_menus(p), 2);
    ASSERT_EQ((int)view_of(p).openRow, 1);
    ASSERT_STR_EQ(menu_of(p).menuViews[1].menuLayout.rows[0].title.UTF8String, "Inner");
    [g_told removeAllObjects];
    click_row(p, 1, 1);
    pump();
    ASSERT_TRUE(logged(@[ @"close Quartz", @"close Help", @"do Other" ]));
    end_program(p);
}

static void test_field_menu_rows_still_work(void) {
    Program p = open_help();
    [g_told removeAllObjects];
    key(p, GDK_KEY_Down);
    key(p, GDK_KEY_Down);
    key(p, GDK_KEY_Return);
    ASSERT_TRUE(logged(@[ @"close Help", @"do About" ]));
    end_program(p);
}

/* --- Emptying and closing --- */

static void test_field_escape_twice(void) {
    Program p = open_help();
    type(p, "qui");
    key(p, GDK_KEY_Escape);
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_STR_EQ(field_of(p).stringValue.UTF8String, "");
    ASSERT_TRUE(shows(p, @"Contents|-|About"));
    type(p, "c"); /* the field has the focus still */
    ASSERT_STR_EQ(field_of(p).stringValue.UTF8String, "c");
    key(p, GDK_KEY_Escape);
    key(p, GDK_KEY_Escape);
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE(menu_of(p).search == nil);
    end_program(p);
}

static void test_field_button_empties_it(void) {
    Program p = open_help();
    _CRModernMenuSearchBar *bar = menu_of(p).search.bar;
    ASSERT_TRUE(NSIsEmptyRect(bar.clearButtonRect));
    type(p, "qui");
    ASSERT_TRUE(!NSIsEmptyRect(bar.clearButtonRect));
    NSRect button = [bar convertRect:bar.clearButtonRect toView:view_of(p)];
    click_at(view_of(p), middle(button));
    pump();
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_TRUE(shows(p, @"Contents|-|About"));
    ASSERT_TRUE(NSIsEmptyRect(bar.clearButtonRect));
    type(p, "qui");
    ASSERT_TRUE(shows(p, @"Quick"));
    end_program(p);
}

/* --- The size --- */

static void test_field_the_menu_keeps_its_width_and_place(void) {
    Program p = make_program(YES);
    add(p.edit, @"Quilt with a title which is so long that no menu of a usual width has the room for all of it, to its last word",
        p.target);
    pump();
    click_bar(p, 2);
    pump();
    _CRModernMenuView *view = view_of(p);
    NSRect empty = view.menuRect;
    ASSERT_TRUE(empty.size.width >= CR_MM_SEARCH_WIDTH);
    ASSERT_EQ((int)view.frame.size.height, (int)view.window.contentView.frame.size.height);
    /* no higher than what is in it */
    ASSERT_EQ((int)empty.size.height, (int)view.menuLayout.size.height);
    ASSERT_TRUE(empty.size.height < [_CRModernMenuSearch greatestHeight]);
    int x, y, nowX, nowY;
    GdkWindow *window = gtk_widget_get_window([(_CRPopupWindow *)view.window _gtkWindowWidget]);
    gdk_window_get_origin(window, &x, &y);
    type(p, "quil");
    ASSERT_EQ((int)view.menuRect.size.width, (int)empty.size.width);
    _CRModernMenuRow *row = view.menuLayout.rows[1];
    ASSERT_TRUE(row.shownText.length < row.title.length && [row.shownText hasSuffix:@"last word"]);
    gdk_window_get_origin(window, &nowX, &nowY);
    ASSERT_TRUE(nowX == x && nowY == y);
    end_program(p);
}

/* Near the lower edge of the screen the menu is above the bar: the field stays where it is, whatever the number of rows */
static void test_field_above_the_bar(void) {
    Program p = make_program(YES);
    [p.window setFrameTopLeftPoint:NSMakePoint(100, NSMinY(NSScreen.mainScreen.frame) + 240)];
    pump();
    click_bar(p, 2);
    pump();
    _CRModernMenuView *view = view_of(p);
    ASSERT_TRUE(menu_of(p).session.popups[0].placement.above);
    ASSERT_TRUE(shows(p, @"Contents|-|About"));
    ASSERT_EQ((int)view.menuRect.size.height, (int)[_CRModernMenuSearch greatestHeight]);
    int y, nowY;
    GdkWindow *window = gtk_widget_get_window([(_CRPopupWindow *)view.window _gtkWindowWidget]);
    gdk_window_get_origin(window, NULL, &y);
    type(p, "qui");
    ASSERT_TRUE(shows(p, @"Quick"));
    gdk_window_get_origin(window, NULL, &nowY);
    ASSERT_EQ(nowY, y);
    ASSERT_EQ((int)view.menuRect.size.height, (int)[_CRModernMenuSearch greatestHeight]);
    end_program(p);
}

static void test_field_as_many_results_as_there_can_be(void) {
    Program p = make_program(YES);
    for (int i = 0; i < 30; i++) add(p.edit, [NSString stringWithFormat:@"Many %d", i], p.target).keyEquivalent = @"";
    pump();
    click_bar(p, 2);
    type(p, "many");
    _CRModernMenuView *view = view_of(p);
    ASSERT_EQ((int)view.menuLayout.rows.count, 11);
    ASSERT_TRUE(view.menuLayout.size.height <= [_CRModernMenuSearch greatestHeight]);
    ASSERT_TRUE(view.menuLayout.maximumScrollOffset == 0.0);
    ASSERT_EQ((int)view.frame.size.height, (int)view.window.contentView.frame.size.height);
    end_program(p);
}

static void test_field_more_text_than_fits(void) {
    Program p = open_help();
    NSRect menu = view_of(p).menuRect;
    for (int i = 0; i < 8; i++) type(p, "abcdefghijklmnopqrst");
    ASSERT_EQ((int)field_of(p).stringValue.length, 160);
    ASSERT_EQ((int)view_of(p).menuRect.size.width, (int)menu.size.width);
    ASSERT_TRUE(NSMaxX(field_of(p).frame) <= NSMinX(menu_of(p).search.bar.clearButtonRect));
    end_program(p);
}

/* --- The colours --- */

static void test_field_follows_the_appearance(void) {
    Program p = open_help();
    ASSERT_TRUE(!menu_of(p).search.bar.dark);
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    BOOL dark = menu_of(p).search.bar.dark;
    NSApp.appearance = nil;
    ASSERT_TRUE(dark && !menu_of(p).search.bar.dark);
    end_program(p);
}

/* --- The shortcut --- */

static void test_field_shortcut(void) {
    Program p = make_program(YES);
    ASSERT_TRUE(slash_key(p, GDK_KEY_question));
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_TRUE(shows(p, @"Contents|-|About"));
    type(p, "qui");
    ASSERT_TRUE(shows(p, @"Quick"));
    key(p, GDK_KEY_Escape);
    key(p, GDK_KEY_Escape);
    key(p, GDK_KEY_Escape);
    /* the Help menu is the program's, but not in the bar */
    NSApp.helpMenu = [[NSMenu alloc] initWithTitle:@"Elsewhere"];
    slash_key(p, GDK_KEY_question);
    ASSERT_EQ(open_menus(p), 0);
    NSApp.helpMenu = nil;
    slash_key(p, GDK_KEY_question);
    ASSERT_EQ(open_menus(p), 0);
    end_program(p);
}

/* It is open: the text stays, and so does the keyboard, also when a result is chosen */
static void test_field_shortcut_with_the_search_open(void) {
    Program p = make_program(YES);
    slash_key(p, GDK_KEY_question);
    type(p, "qu");
    for (int chosen = 0; chosen < 2; chosen++) {
        if (chosen) key(p, GDK_KEY_Down);
        pump();
        int row = (int)view_of(p).focusedRow, results = (int)menu_of(p).shownResult.menuViews.count;
        ASSERT_EQ(row >= 0, chosen);
        [g_told removeAllObjects];
        slash_key(p, GDK_KEY_question);
        pump();
        ASSERT_TRUE(logged(@[]));
        ASSERT_EQ(open_menus(p), 1);
        ASSERT_STR_EQ(field_of(p).stringValue.UTF8String, "qu");
        ASSERT_EQ((int)view_of(p).focusedRow, row);
        ASSERT_EQ((int)menu_of(p).shownResult.menuViews.count, results);
    }
    type(p, "i");
    ASSERT_STR_EQ(field_of(p).stringValue.UTF8String, "qui");
    end_program(p);
}

/* An item of the program has it as well: as on macOS the search opens, and the item doesn't show it. Without a search the
   item keeps it. */
static void test_field_shortcut_of_the_program(void) {
    const NSEventModifierFlags control = NSEventModifierFlagControl, shift = NSEventModifierFlagShift;
    const struct { NSString *key; NSEventModifierFlags flags; const char *text; } keys[] = {
        { @"?", control, "Ctrl+?" }, { @"?", control | shift, "Ctrl+Shift+?" }, { @"/", control | shift, "Ctrl+Shift+/" },
    };
    Program p = make_program(YES);
    for (int i = 0; i < 6; i++) {
        NSMenuItem *item = i < 3 ? p.help.itemArray[0] : p.edit.itemArray[1]; /* Contents, Quick */
        item.keyEquivalent = keys[i % 3].key;
        item.keyEquivalentModifierMask = keys[i % 3].flags;
        NSString *performed = [@"do " stringByAppendingString:item.title];
        pump();
        [g_told removeAllObjects];
        slash_key(p, GDK_KEY_question);
        ASSERT_EQ(open_menus(p), 1);
        ASSERT_TRUE(![g_told containsObject:performed]);
        ASSERT_TRUE(view_of(p).menuLayout.rows[1].shortcut == nil);
        type(p, "quick"); /* (the search leaves the Help menu itself out) */
        ASSERT_TRUE(view_of(p).menuLayout.rows[1].representedObject != nil);
        ASSERT_TRUE(view_of(p).menuLayout.rows[1].shortcut == nil);
        for (int k = 0; k < 3; k++) key(p, GDK_KEY_Escape);
        ASSERT_TRUE(menu_of(p).session == nil);
        pump();
        /* no search */
        NSApp.helpMenu = nil;
        [g_told removeAllObjects];
        slash_key(p, GDK_KEY_question);
        ASSERT_EQ(open_menus(p), 0);
        ASSERT_TRUE([g_told containsObject:performed]);
        click_bar(p, i < 3 ? 2 : 1);
        ASSERT_STR_EQ(view_of(p).menuLayout.rows[i < 3 ? 0 : 1].shortcut.UTF8String ?: "none", keys[i % 3].text);
        click_bar(p, i < 3 ? 2 : 1);
        NSApp.helpMenu = p.help;
        item.keyEquivalent = @"";
        pump();
    }
    end_program(p);
}

/* The other windows of the program have no menu bar, so there is no search to open: the item is performed */
static void test_field_shortcut_in_a_window_without_a_menu_bar(void) {
    Program p = make_program(YES);
    p.help.itemArray[0].keyEquivalent = @"?";
    p.help.itemArray[0].keyEquivalentModifierMask = NSEventModifierFlagControl;
    NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(120, 120, 200, 100)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    other.releasedWhenClosed = NO;
    render_make_key(other);
    pump();
    ASSERT_TRUE([other _modernMenu] == nil);
    [g_told removeAllObjects];
    _cr_gtk_test_window_key([other _gtkWindowWidget], GDK_KEY_question, 61, GDK_CONTROL_MASK | GDK_SHIFT_MASK);
    ASSERT_TRUE([g_told containsObject:@"do Contents"]);
    ASSERT_EQ(open_menus(p), 0);
    [other close];
    end_program(p);
}

static void test_field_shortcut_when_the_menu_does_not_fit_into_the_bar(void) {
    Program p = make_program(YES);
    for (int i = 0; i < 12; i++) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
        NSMenu *menu = [[NSMenu alloc] initWithTitle:[NSString stringWithFormat:@"Number %d", i]];
        item.title = menu.title;
        item.submenu = menu;
        add(menu, @"Inside", p.target);
        [NSApp.mainMenu insertItem:item atIndex:2];
    }
    pump();
    slash_key(p, GDK_KEY_question);
    pump();
    ASSERT_EQ(open_menus(p), 2);
    ASSERT_TRUE(menu_of(p).menuViews[1].menuLayout.rows[0].view == menu_of(p).search.bar);
    type(p, "qui");
    ASSERT_EQ((int)menu_of(p).menuViews[1].menuLayout.rows.count, 2);
    [g_told removeAllObjects];
    key(p, GDK_KEY_Down);
    pump();
    ASSERT_EQ((int)menu_of(p).shownResult.menuViews.count, 1);
    key(p, GDK_KEY_Return);
    ASSERT_TRUE([g_told containsObject:@"do Quick"]);
    /* with that menu open, and another one in it */
    for (int deep = 0; deep < 2; deep++) {
        pump();
        click_bar(p, (int)menu_of(p).bar.barLayout.items.count - 1);
        key(p, GDK_KEY_Down);
        if (deep) key(p, GDK_KEY_Right);
        ASSERT_EQ(open_menus(p), 1 + deep);
        slash_key(p, GDK_KEY_question);
        pump();
        ASSERT_EQ(open_menus(p), 2);
        ASSERT_TRUE(menu_of(p).menuViews[1].menuLayout.rows[0].view == menu_of(p).search.bar);
        type(p, "q");
        slash_key(p, GDK_KEY_question);
        ASSERT_EQ(open_menus(p), 2);
        ASSERT_STR_EQ(field_of(p).stringValue.UTF8String, "q");
        for (int i = 0; i < 4; i++) key(p, GDK_KEY_Escape);
        ASSERT_TRUE(menu_of(p).session == nil);
    }
    end_program(p);
}

/* Needs a keymap with a US and a Russian layout; "," is what Shift and this key type on the second */
static void test_field_shortcut_with_a_russian_layout(void) {
    uint32_t letters[8];
    if (_crb_letters_in_layouts(38, letters, 8) == 0) return;
    Program p = make_program(YES);
    slash_key(p, GDK_KEY_question);
    ASSERT_EQ(open_menus(p), 1);
    click_bar(p, 2);
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE(_crb_layout_has_other_script(',', 61) && !_crb_layout_has_other_script('?', 61));
    slash_key(p, GDK_KEY_comma);
    ASSERT_EQ(open_menus(p), 1);
    end_program(p);
}

#endif /* CR_GTK == 3 */

void run_modern_field_tests(void) {
    RUN_TEST(test_field_switched_off);
    RUN_TEST(test_field_which_key_it_is);
#if CR_GTK == 3
    RUN_TEST(test_field_is_in_the_help_menu_only);
    RUN_TEST(test_field_has_the_focus);
    RUN_TEST(test_field_placeholder_and_input_method);
    RUN_TEST(test_field_shows_results);
    RUN_TEST(test_field_the_index_is_made_before_the_menu_is_read);
    RUN_TEST(test_field_menu_changes_while_it_is_open);
    RUN_TEST(test_field_return_performs_the_chosen_result);
    RUN_TEST(test_field_arrows_and_typing);
    RUN_TEST(test_field_click_performs);
    RUN_TEST(test_field_disabled_result);
    RUN_TEST(test_field_result_with_a_submenu);
    RUN_TEST(test_field_menu_rows_still_work);
    RUN_TEST(test_field_escape_twice);
    RUN_TEST(test_field_button_empties_it);
    RUN_TEST(test_field_the_menu_keeps_its_width_and_place);
    RUN_TEST(test_field_above_the_bar);
    RUN_TEST(test_field_as_many_results_as_there_can_be);
    RUN_TEST(test_field_more_text_than_fits);
    RUN_TEST(test_field_follows_the_appearance);
    RUN_TEST(test_field_shortcut);
    RUN_TEST(test_field_shortcut_with_the_search_open);
    RUN_TEST(test_field_shortcut_of_the_program);
    RUN_TEST(test_field_shortcut_in_a_window_without_a_menu_bar);
    RUN_TEST(test_field_shortcut_when_the_menu_does_not_fit_into_the_bar);
    RUN_TEST(test_field_shortcut_with_a_russian_layout);
#endif
}
