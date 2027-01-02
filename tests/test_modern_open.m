/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The menu bar which ApeKitten draws, in its window, and its menus (_CRModernMenuController.h): the room it takes, opening
 * with the pointer and with the keyboard, submenus, what is performed and when, all the ways a menu is closed, changes of
 * the menus while they are open, and a menu without a bar. The events are those of the user (menu_events.h), the clock is
 * the test's. Suite "modernopen", on Windows "modern_open". Without popup windows only that there is no such bar.
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "test_harness.h"
#include "menu_events.h"
#import "../ApeKitten/AppKit/_CRAppKitInternal.h"
#import "../ApeKitten/AppKit/_CRMenus.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuContrast.h"
#import "../ApeKitten/AppKit/_CRModernMenuController.h"
#import "../ApeKitten/AppKit/_CRModernMenuMetrics.h"
#include <math.h>

static void pump(void) { menu_pump(); }

/* --- The program --- */

static NSMutableArray<NSString *> *g_told;

@interface CROpenTestTarget : NSObject <NSMenuDelegate>
@property (nonatomic, copy) void (^onAction)(void);
@end
@implementation CROpenTestTarget
- (void)act:(NSMenuItem *)sender {
    [g_told addObject:[@"do " stringByAppendingString:sender.title]];
    if ([_CRPopupSession currentSession]) [g_told addObject:@"(a session is open)"];
    if (self.onAction) self.onAction();
}
- (void)menuNeedsUpdate:(NSMenu *)menu { [g_told addObject:[@"update " stringByAppendingString:menu.title]]; }
- (void)menuWillOpen:(NSMenu *)menu { [g_told addObject:[@"open " stringByAppendingString:menu.title]]; }
- (void)menuDidClose:(NSMenu *)menu { [g_told addObject:[@"close " stringByAppendingString:menu.title]]; }
@end

typedef struct {
    NSWindow *window;
    NSMenu *file, *edit, *with, *deep;
    CROpenTestTarget *target;
} Program;

static NSTimeInterval g_now;
static NSTimeInterval test_clock(void) { return g_now; }

static void begin(BOOL modern) {
    render_prepare_colours();
    g_told = [NSMutableArray array];
    g_now = 100.0;
    _CRModernMenuResetForTests(modern ? -1 : 0);
    CRSetModernMenusEnabled(YES);
    _CRModernMenuClock = test_clock;
}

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

/* File: New, With > (One, Deep > (End), Two), -, Close;  Edit: Copy */
static NSMenu *make_menu(Program *p) {
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    p->file = add_menu(main, @"File", p->target);
    add(p->file, @"New", p->target);
    p->with = add_menu(p->file, @"With", p->target);
    add(p->with, @"One", p->target);
    p->deep = add_menu(p->with, @"Deep", p->target);
    add(p->deep, @"End", p->target);
    add(p->with, @"Two", p->target);
    [p->file addItem:[NSMenuItem separatorItem]];
    add(p->file, @"Close", p->target);
    p->edit = add_menu(main, @"Edit", p->target);
    add(p->edit, @"Copy", p->target);
    return main;
}

static Program make_program(BOOL modern) {
    begin(modern);
    Program p;
    p.target = [[CROpenTestTarget alloc] init];
    NSApp.mainMenu = make_menu(&p);
    p.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 200)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                     NSWindowStyleMaskResizable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    p.window.releasedWhenClosed = NO;
    render_make_key(p.window);
    pump();
    [g_told removeAllObjects];
    return p;
}

static void end_program(Program p) {
    p.target.onAction = nil;
    [p.window close];
    NSApp.mainMenu = nil;
    pump();
    _CRModernMenuClock = NULL;
    _CRModernMenuResetForTests(-1);
}

static void test_open_switched_off(void) {
    Program p = make_program(NO);
    ASSERT_TRUE([p.window _modernMenu] == nil);
    ASSERT_TRUE(has_native_menu_bar(p.window));
    end_program(p);
}

#ifdef HAS_POPUPS

static _CRModernMenuController *menu_of(Program p) { return [p.window _modernMenu]; }
static int open_menus(Program p) { return (int)menu_of(p).menuViews.count; }

static BOOL logged(NSArray<NSString *> *wanted) {
    BOOL same = [g_told isEqual:wanted];
    if (!same) fprintf(stderr, "  got: %s\n", [g_told componentsJoinedByString:@", "].UTF8String);
    [g_told removeAllObjects];
    return same;
}

/* --- The user --- */

static NSPoint middle(NSRect r) { return NSMakePoint(floor(NSMidX(r)), floor(NSMidY(r))); }

static void on_bar(Program p, int item, Act act) {
    _CRModernMenuBarView *bar = menu_of(p).bar;
    user_act(bar, middle(bar.barLayout.items[(NSUInteger)item].frame), act, act == MOVE ? 0 : 1);
}

static void click_bar(Program p, int item) {
    on_bar(p, item, DOWN);
    on_bar(p, item, UP);
}

static void on_row(Program p, int level, int row, Act act) {
    NSArray<_CRModernMenuView *> *views = menu_of(p).menuViews;
    if (level >= (int)views.count) return;
    user_act(views[(NSUInteger)level], middle([views[(NSUInteger)level] rectOfRow:row]), act, act == MOVE ? 0 : 1);
}

/* The first move in a menu which has just opened may be none */
static void go_to_row(Program p, int level, int row) {
    on_row(p, level, 0, MOVE);
    on_row(p, level, row, MOVE);
}

static void click_row(Program p, int level, int row) {
    on_row(p, level, row, DOWN);
    on_row(p, level, row, UP);
}

static void key(Program p, UserKey k) { user_key(p.window, k, 0); }
static void alt(Program p, BOOL press) { user_alt(p.window, press); }

/* The clock goes on; the timer runs if it is due */
static void wait_for(Program p, NSTimeInterval seconds) {
    g_now += seconds;
    _CRModernMenuController *m = menu_of(p);
    if (m.timerTime >= 0.0 && m.timerTime <= g_now) [m timerFired];
}

/* --- The bar --- */

static void test_open_bar_in_the_window(void) {
    Program p = make_program(YES);
    _CRModernMenuController *m = menu_of(p);
    ASSERT_TRUE(m != nil && m.bar != nil);
    ASSERT_TRUE(!has_native_menu_bar(p.window)); /* none of the toolkit */
    ASSERT_TRUE(m.bar.window == p.window);
    ASSERT_EQ((int)m.bar.barLayout.items.count, 2);
    ASSERT_EQ((int)m.bar.frame.size.height, (int)CR_MM_BAR_HEIGHT);
    ASSERT_EQ((int)m.bar.frame.size.width, 400);
    /* above the content, whose size is what the program asked for */
    NSSize content = p.window.contentView.frame.size;
    ASSERT_EQ((int)content.width, 400);
    ASSERT_EQ((int)content.height, 200);
    ASSERT_EQ((int)p.window.frame.size.height, 200 + (int)CR_MM_BAR_HEIGHT);
    NSRect inWindow = [m.bar convertRect:m.bar.bounds toView:nil];
    ASSERT_EQ((int)NSMinY(inWindow), 200);
    [p.window setContentSize:NSMakeSize(500, 260)];
    pump();
    ASSERT_EQ((int)p.window.contentView.frame.size.height, 260);
    ASSERT_EQ((int)m.bar.frame.size.width, 500);
    ASSERT_TRUE(m.bar.barLayout.size.width == 500.0);
    end_program(p);
}

#ifndef _WIN32

static gboolean bar_draws_cb(GtkWidget *widget, cairo_t *cr, gpointer data) {
    (void)widget;
    GdkRectangle clip, *painted = data;
    if (gdk_cairo_get_clip_rectangle(cr, &clip)) gdk_rectangle_union(painted, &clip, painted);
    return FALSE;
}

/* Was the item painted since the last time? */
static BOOL painted_item(Program p, int item, GdkRectangle *painted) {
    pump();
    NSRect all = NSMakeRect(painted->x, painted->y, painted->width, painted->height);
    *painted = (GdkRectangle){ 0, 0, 0, 0 };
    return NSContainsRect(all, menu_of(p).bar.barLayout.items[(NSUInteger)item].frame);
}

/* On a desktop where GTK draws the title bar the menu bar is below that, not at the top of the GdkWindow */
static void test_open_bar_below_a_title_bar_is_painted(void) {
    Program p = make_program(YES);
    GtkWidget *w = [p.window _gtkWindowWidget];
    [p.window orderOut:nil];
    gtk_widget_unrealize(w);
    GtkWidget *title = gtk_header_bar_new();
    gtk_widget_set_size_request(title, -1, 60);
    gtk_widget_show(title);
    gtk_window_set_titlebar(GTK_WINDOW(w), title);
    render_make_key(p.window);
    pump();
    GtkWidget *bar = [menu_of(p).bar _gtkWidget];
    GtkAllocation at;
    gtk_widget_get_allocation(bar, &at);
    ASSERT_TRUE(at.y >= 60);
    GdkRectangle painted = { 0, 0, 0, 0 };
    gulong handler = g_signal_connect(bar, "draw", G_CALLBACK(bar_draws_cb), &painted);
    on_bar(p, 0, MOVE);
    ASSERT_TRUE(painted_item(p, 0, &painted));
    click_bar(p, 0);
    ASSERT_TRUE(painted_item(p, 0, &painted));
    on_bar(p, 1, MOVE); /* Edit opens: both items change */
    ASSERT_EQ((int)menu_of(p).bar.openItem, 1);
    pump();
    GdkRectangle both = painted;
    ASSERT_TRUE(painted_item(p, 0, &painted));
    painted = both;
    ASSERT_TRUE(painted_item(p, 1, &painted));
    key(p, UserKeyEscape);
    key(p, UserKeyEscape);
    ASSERT_TRUE(painted_item(p, 1, &painted));
    g_signal_handler_disconnect(bar, handler);
    end_program(p);
}

#endif /* _WIN32 */

static void test_open_bar_comes_and_goes(void) {
    Program p = make_program(YES);
    NSMenu *menu = NSApp.mainMenu;
    NSApp.mainMenu = nil;
    pump();
    ASSERT_TRUE(menu_of(p) == nil);
    ASSERT_EQ((int)p.window.contentView.frame.size.height, 200);
    ASSERT_EQ((int)p.window.frame.size.height, 200);
    NSApp.mainMenu = menu;
    pump();
    ASSERT_TRUE(menu_of(p) != nil);
    ASSERT_EQ((int)p.window.contentView.frame.size.height, 200);
    ASSERT_EQ((int)p.window.frame.size.height, 200 + (int)CR_MM_BAR_HEIGHT);
    /* new titles and items */
    NSMenuItem *edit = menu.itemArray[1];
    edit.title = @"Change";
    edit.submenu.title = @"Change";
    add_menu(menu, @"Help", p.target);
    pump();
    NSArray<_CRModernMenuBarItem *> *items = menu_of(p).bar.barLayout.items;
    ASSERT_EQ((int)items.count, 3);
    ASSERT_STR_EQ(items[1].title.UTF8String, "Change");
    /* another menu */
    NSMenu *other = [[NSMenu alloc] initWithTitle:@"Other"];
    add_menu(other, @"Only", p.target);
    NSApp.mainMenu = other;
    pump();
    ASSERT_EQ((int)menu_of(p).bar.barLayout.items.count, 1);
    end_program(p);
}

static void test_open_bar_keeps_the_toolbar_and_a_new_content(void) {
    Program p = make_program(YES);
    p.window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"modernopen"];
    pump();
    _CRModernMenuBarView *bar = menu_of(p).bar;
    ASSERT_TRUE(bar != nil && bar.window == p.window);
    ASSERT_EQ((int)p.window.contentView.frame.size.height, 200);
    ASSERT_EQ((int)NSMaxY([bar convertRect:bar.bounds toView:nil]), (int)p.window.frame.size.height);
    p.window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    pump();
    ASSERT_TRUE(menu_of(p).bar == bar);
    ASSERT_EQ((int)p.window.contentView.frame.size.height, 200);
    click_bar(p, 0);
    ASSERT_EQ(open_menus(p), 1);
    end_program(p);
}

/* --- The pointer --- */

static void test_open_by_a_press(void) {
    Program p = make_program(YES);
    on_bar(p, 0, MOVE);
    ASSERT_EQ((int)menu_of(p).bar.highlightedItem, 0);
    on_bar(p, 0, DOWN);
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_EQ((int)menu_of(p).bar.openItem, 0);
    on_bar(p, 0, UP);
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_TRUE(logged(@[ @"update File", @"open File" ]));
    ASSERT_EQ((int)menu_of(p).menuViews[0].menuLayout.rows.count, 4);
    ASSERT_TRUE(p.window.isKeyWindow);
    /* directly below the bar, at the left edge of its item */
    pump();
    _CRModernMenuView *view = menu_of(p).menuViews[0];
    int wx, wy, mx, my;
    window_origin(p.window, &wx, &wy);
    window_origin(view.window, &mx, &my);
    ASSERT_EQ(mx + (int)view.menuRect.origin.x, wx + (int)menu_of(p).bar.barLayout.items[0].frame.origin.x);
    ASSERT_EQ(my + (int)view.menuRect.origin.y, wy + (int)CR_MM_BAR_HEIGHT);
    /* the same item again closes it */
    click_bar(p, 0);
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE(menu_of(p).session == nil && [_CRPopupSession currentSession] == nil);
    ASSERT_TRUE(logged(@[ @"close File" ]));
    end_program(p);
}

static void test_open_changes_to_the_next_item(void) {
    Program p = make_program(YES);
    click_bar(p, 0);
    on_bar(p, 1, MOVE);
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_EQ((int)menu_of(p).bar.openItem, 1);
    ASSERT_TRUE(logged(@[ @"update File", @"open File", @"update Edit", @"close File", @"open Edit" ]));
    /* in the menu the item has no highlight of the pointer */
    go_to_row(p, 0, 0);
    ASSERT_EQ((int)menu_of(p).bar.highlightedItem, -1);
    end_program(p);
    ASSERT_TRUE(logged(@[ @"close Edit" ]));
}

static void test_open_performs_after_closing(void) {
    Program p = make_program(YES);
    click_bar(p, 0);
    go_to_row(p, 0, 3);
    ASSERT_EQ((int)menu_of(p).menuViews[0].highlightedRow, 3);
    click_row(p, 0, 3);
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE(logged(@[ @"update File", @"open File", @"close File", @"do Close" ]));
    pump();
    ASSERT_TRUE(logged(@[]));
    end_program(p);
}

static void test_open_submenu_after_the_delay(void) {
    Program p = make_program(YES);
    click_bar(p, 0);
    go_to_row(p, 0, 1);
    wait_for(p, 0.39);
    ASSERT_EQ(open_menus(p), 1);
    wait_for(p, 0.02);
    ASSERT_EQ(open_menus(p), 2);
    ASSERT_EQ((int)menu_of(p).menuViews[0].openRow, 1);
    ASSERT_TRUE(logged(@[ @"update File", @"open File", @"update With", @"open With" ]));
    pump();
    /* right of the menu, a little over it */
    _CRModernMenuView *first = menu_of(p).menuViews[0], *second = menu_of(p).menuViews[1];
    int ax, ay, bx, by;
    window_origin(first.window, &ax, &ay);
    window_origin(second.window, &bx, &by);
    ASSERT_EQ(bx + (int)second.menuRect.origin.x, ax + (int)(NSMaxX(first.menuRect) - CR_MM_SUBMENU_OVERLAP));
    ASSERT_EQ(by + (int)[second rectOfRow:0].origin.y, ay + (int)[first rectOfRow:1].origin.y);
    /* a click opens the next one at once */
    go_to_row(p, 1, 1);
    click_row(p, 1, 1);
    ASSERT_EQ(open_menus(p), 3);
    go_to_row(p, 2, 0);
    click_row(p, 2, 0);
    ASSERT_TRUE(logged(@[ @"update Deep", @"open Deep", @"close Deep", @"close With", @"close File", @"do End" ]));
    end_program(p);
}

/* As it is drawn: beside another row the one with the open submenu is not highlighted */
static void test_open_one_item_is_highlighted(void) {
    Program p = make_program(YES);
    click_bar(p, 0);
    go_to_row(p, 0, 1);
    wait_for(p, 0.41);
    ASSERT_EQ(open_menus(p), 2);
    NSArray<_CRModernMenuRow *> *rows = menu_of(p).menuViews[0].menuLayout.rows;
    NSMenuItem *opener = rows[1].item, *other = rows[0].item;
    ASSERT_TRUE(opener.isHighlighted && !other.isHighlighted);
    go_to_row(p, 0, 0);
    ASSERT_EQ(open_menus(p), 2);
    ASSERT_TRUE(!opener.isHighlighted && other.isHighlighted);
    go_to_row(p, 1, 0); /* into the submenu */
    ASSERT_EQ(open_menus(p), 2);
    ASSERT_TRUE(opener.isHighlighted && !other.isHighlighted);
    end_program(p);
}

static void test_open_press_outside(void) {
    Program p = make_program(YES);
    click_bar(p, 0);
    user_act(p.window.contentView, NSMakePoint(390, 190), DOWN, 1);
    user_act(p.window.contentView, NSMakePoint(390, 190), UP, 1);
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    ASSERT_TRUE(logged(@[ @"update File", @"open File", @"close File" ]));
    end_program(p);
}

/* --- The keyboard --- */

static void test_open_by_f10_and_arrows(void) {
    Program p = make_program(YES);
    key(p, UserKeyF10);
    ASSERT_EQ((int)menu_of(p).bar.focusedItem, 0);
    ASSERT_TRUE(menu_of(p).bar.accessKeys != nil);
    ASSERT_EQ(open_menus(p), 0);
    key(p, UserKeyRight);
    ASSERT_EQ((int)menu_of(p).bar.focusedItem, 1);
    key(p, UserKeyLeft);
    key(p, UserKeyDown);
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_EQ((int)menu_of(p).menuViews[0].focusedRow, 0);
    key(p, UserKeyDown);
    key(p, UserKeyRight);
    ASSERT_EQ(open_menus(p), 2);
    ASSERT_EQ((int)menu_of(p).menuViews[1].focusedRow, 0);
    key(p, UserKeyEscape);
    ASSERT_EQ(open_menus(p), 1);
    key(p, UserKeyDown);
    ASSERT_EQ((int)menu_of(p).menuViews[0].focusedRow, 3);
    [g_told removeAllObjects];
    key(p, UserKeyReturn);
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE(logged(@[ @"close File", @"do Close" ]));
    ASSERT_TRUE(menu_of(p).session == nil);
    end_program(p);
}

static void test_open_by_alt(void) {
    Program p = make_program(YES);
    alt(p, YES);
    alt(p, NO);
    ASSERT_EQ((int)menu_of(p).bar.focusedItem, 0);
    alt(p, YES);
    alt(p, NO);
    ASSERT_EQ((int)menu_of(p).bar.focusedItem, -1);
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    /* a press in the window between: it was not Alt alone */
    alt(p, YES);
    user_act(p.window.contentView, NSMakePoint(200, 100), DOWN, 1);
    user_act(p.window.contentView, NSMakePoint(200, 100), UP, 1);
    alt(p, NO);
    ASSERT_EQ((int)menu_of(p).bar.focusedItem, -1);
    /* with a letter */
    alt(p, YES);
    user_key(p.window, 'e', NSEventModifierFlagOption);
    alt(p, NO);
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_EQ((int)menu_of(p).bar.openItem, 1);
    ASSERT_EQ((int)menu_of(p).menuViews[0].focusedRow, 0);
    key(p, UserKeyEscape);
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_EQ((int)menu_of(p).bar.focusedItem, 1);
    key(p, UserKeyEscape);
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    end_program(p);
}

static void test_open_key_equivalents_work(void) {
    Program p = make_program(YES);
    NSMenuItem *copy = p.edit.itemArray[0];
    copy.keyEquivalent = @"k";
    copy.keyEquivalentModifierMask = NSEventModifierFlagControl;
    NSMenuItem *new = p.file.itemArray[0];
    new.keyEquivalent = @"e"; /* Alt+E is the menu Edit too: the item goes first */
    new.keyEquivalentModifierMask = NSEventModifierFlagOption;
    pump();
    [g_told removeAllObjects];
    user_key(p.window, 'k', NSEventModifierFlagControl);
    ASSERT_TRUE([g_told containsObject:@"do Copy"]);
    [g_told removeAllObjects];
    user_key(p.window, 'e', NSEventModifierFlagOption);
    ASSERT_TRUE([g_told containsObject:@"do New"]);
    ASSERT_EQ(open_menus(p), 0);
    end_program(p);
}

static void test_open_key_equivalent_with_a_menu_open(void) {
    Program p = make_program(YES);
    NSMenuItem *copy = p.edit.itemArray[0];
    copy.keyEquivalent = @"k";
    copy.keyEquivalentModifierMask = NSEventModifierFlagControl;
    pump();
    /* of another menu than the open one, once, after that has closed */
    click_bar(p, 0);
    [g_told removeAllObjects];
    user_key(p.window, 'k', NSEventModifierFlagControl);
    ASSERT_TRUE(logged(@[ @"close File", @"do Copy" ]));
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE(menu_of(p).session == nil);
    /* a disabled one does nothing, and the menu stays */
    copy.enabled = NO;
    click_bar(p, 0);
    [g_told removeAllObjects];
    user_key(p.window, 'k', NSEventModifierFlagControl);
    ASSERT_TRUE(logged(@[]));
    ASSERT_EQ(open_menus(p), 1);
    end_program(p);
}

#ifdef _WIN32
#define KEY_SLASH VK_OEM_2
#else
#define KEY_SLASH GDK_KEY_question
#endif

/* The keyboard is in the bar and no menu is open: after Escape, F10 or Alt, also with the focus in a text field */
static void test_open_key_equivalents_in_the_bar(void) {
    const NSEventModifierFlags control = NSEventModifierFlagControl;
    Program p = make_program(YES);
    NSMenuItem *copy = p.edit.itemArray[0];
    copy.keyEquivalent = @"k";
    copy.keyEquivalentModifierMask = control;
    NSMenu *help = add_menu(NSApp.mainMenu, @"Help", p.target);
    NSMenuItem *contents = add(help, @"Contents", p.target);
    contents.keyEquivalent = @"?"; /* the search has it */
    contents.keyEquivalentModifierMask = control;
    NSApp.helpMenu = help;
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 20, 200, 24)];
    [p.window.contentView addSubview:field];
    pump();
    for (int how = 0; how < 6; how++) {
        [p.window makeFirstResponder:how < 3 ? nil : field];
        /* straight from the window */
        user_key(p.window, KEY_SLASH, control | NSEventModifierFlagShift);
        ASSERT_EQ(open_menus(p), 1);
        ASSERT_TRUE(menu_of(p).search.bar != nil);
        key(p, UserKeyEscape);
        key(p, UserKeyEscape);
        ASSERT_TRUE(menu_of(p).session == nil);
        pump();
        for (int search = 0; search < 2; search++) {
            if (how % 3 == 0) {
                click_bar(p, 0);
                key(p, UserKeyEscape);
            } else if (how % 3 == 1) {
                key(p, UserKeyF10);
            } else {
                alt(p, YES);
                alt(p, NO);
            }
            ASSERT_EQ(open_menus(p), 0);
            ASSERT_TRUE(menu_of(p).bar.focusedItem >= 0); /* (the one which was open last) */
            [g_told removeAllObjects];
            if (!search) {
                user_key(p.window, 'k', control);
                ASSERT_TRUE(logged(@[ @"do Copy" ]));
                ASSERT_TRUE(menu_of(p).session == nil);
                continue;
            }
            user_key(p.window, KEY_SLASH, control | NSEventModifierFlagShift);
            ASSERT_EQ(open_menus(p), 1);
            ASSERT_EQ((int)menu_of(p).bar.openItem, 2);
            ASSERT_TRUE(menu_of(p).search.bar != nil);
            key(p, UserKeyEscape);
            key(p, UserKeyEscape);
            ASSERT_TRUE(menu_of(p).session == nil);
        }
        pump();
    }
    NSApp.helpMenu = nil;
    end_program(p);
}

/* The shortcut of the search, with a menu of the bar open: by the pointer or the keyboard, with submenus and without */
static void test_open_search_with_a_menu_open(void) {
    const NSEventModifierFlags controlShift = NSEventModifierFlagControl | NSEventModifierFlagShift;
    Program p = make_program(YES);
    NSMenu *help = add_menu(NSApp.mainMenu, @"Help", p.target);
    add(help, @"Contents", p.target);
    NSApp.helpMenu = help;
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 20, 200, 24)];
    [p.window.contentView addSubview:field];
    pump();
    [p.window makeFirstResponder:field];
    NSResponder *before = p.window.firstResponder;
    for (int how = 0; how < 4; how++) {
        BOOL keyboard = how & 1, deep = how & 2;
        if (keyboard) {
            user_key(p.window, 'f', NSEventModifierFlagOption);
            for (int i = 0; deep && i < 4; i++) key(p, i & 1 ? UserKeyRight : UserKeyDown);
        } else {
            click_bar(p, 0);
            if (deep) {
                go_to_row(p, 0, 1);
                wait_for(p, 0.5);
            }
        }
        ASSERT_EQ(open_menus(p), !deep ? 1 : keyboard ? 3 : 2);
        ASSERT_EQ((int)menu_of(p).bar.openItem, 0);
        [g_told removeAllObjects];
        user_key(p.window, KEY_SLASH, controlShift);
        ASSERT_TRUE([g_told containsObject:@"close File"] && [g_told containsObject:@"open Help"]);
        ASSERT_EQ(open_menus(p), 1);
        ASSERT_EQ((int)menu_of(p).bar.openItem, 2);
        NSTextField *search = menu_of(p).search.bar.field;
        user_type(p.window, 'c');
        pump();
        ASSERT_STR_EQ(search.stringValue.UTF8String, "c");
        for (int i = 0; i < 3; i++) key(p, UserKeyEscape); /* the text, the menu, the bar */
        ASSERT_TRUE(menu_of(p).session == nil);
        pump();
        ASSERT_TRUE(p.window.firstResponder == before);
    }
    /* an item of the program has the shortcut: with a search to open it doesn't count */
    NSMenuItem *copy = p.edit.itemArray[0];
    copy.keyEquivalent = @"?";
    copy.keyEquivalentModifierMask = NSEventModifierFlagControl;
    for (int search = 1; search >= 0; search--) {
        if (!search) NSApp.helpMenu = nil;
        pump();
        click_bar(p, 0);
        [g_told removeAllObjects];
        user_key(p.window, KEY_SLASH, controlShift);
        ASSERT_EQ([g_told containsObject:@"do Copy"], !search);
        ASSERT_EQ(open_menus(p), search);
        ASSERT_EQ((int)menu_of(p).bar.openItem, search ? 2 : -1);
        for (int i = 0; search && i < 2; i++) key(p, UserKeyEscape);
    }
    end_program(p);
}

static void test_open_alternate_item(void) {
    Program p = make_program(YES);
    p.file.itemArray.lastObject.keyEquivalent = @"w";
    p.file.itemArray.lastObject.keyEquivalentModifierMask = NSEventModifierFlagControl;
    NSMenuItem *all = add(p.file, @"Close all", p.target);
    all.keyEquivalent = @"w";
    all.keyEquivalentModifierMask = NSEventModifierFlagControl | NSEventModifierFlagOption;
    all.alternate = YES;
    pump();
    const NSEventModifierFlags controlAlt = NSEventModifierFlagControl | NSEventModifierFlagOption;
    /* its shortcut, without a menu and with one, whichever of the two shows */
    [g_told removeAllObjects];
    user_key(p.window, 'w', controlAlt);
    ASSERT_TRUE(logged(@[ @"do Close all" ]));
    click_bar(p, 0);
    [g_told removeAllObjects];
    user_key(p.window, 'w', controlAlt);
    ASSERT_TRUE(logged(@[ @"close File", @"do Close all" ]));
    ASSERT_EQ(open_menus(p), 0);
    pump();
    /* Alt opens nothing and closes nothing while it shows the alternate; the second time neither */
    click_bar(p, 0);
    pump();
    ASSERT_EQ(open_menus(p), 1);
    for (int i = 0; i < 2; i++) {
        alt(p, YES);
        ASSERT_STR_EQ(menu_of(p).tracker.menus[0].layout.rows.lastObject.title.UTF8String, "Close all");
        alt(p, NO);
        ASSERT_EQ(open_menus(p), 1);
        ASSERT_STR_EQ(menu_of(p).tracker.menus[0].layout.rows.lastObject.title.UTF8String, "Close");
    }
    /* the program takes the mark away while the menu is open */
    all.alternate = NO;
    pump();
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_EQ(menu_of(p).tracker.menus[0].layout.rows.count, 5);
    end_program(p);
}

/* --- Ends which come from outside, and changes --- */

static void test_open_ends_with_the_activation(void) {
    Program p = make_program(YES);
    click_bar(p, 0);
    go_to_row(p, 0, 1);
    wait_for(p, 0.5);
    ASSERT_EQ(open_menus(p), 2);
    [g_told removeAllObjects];
    _CRWindowKeyStateChanged(p.window, NO);
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE(logged(@[ @"close With", @"close File" ]));
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    ASSERT_TRUE(menu_of(p).timerTime < 0.0);
    /* Alt+Tab: the release of Alt is not seen here */
    _CRWindowKeyStateChanged(p.window, YES);
    alt(p, YES);
    _CRWindowKeyStateChanged(p.window, NO);
    _CRWindowKeyStateChanged(p.window, YES);
    alt(p, NO);
    ASSERT_EQ((int)menu_of(p).bar.focusedItem, -1);
    end_program(p);
}

static void test_open_ends_with_the_window(void) {
    Program p = make_program(YES);
    click_bar(p, 0);
    [g_told removeAllObjects];
    [p.window close];
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    ASSERT_TRUE(logged(@[ @"close File" ]));
    end_program(p);
    /* and the window may go for good while it is open */
    @autoreleasepool {
        p = make_program(YES);
        click_bar(p, 0);
        p.window.releasedWhenClosed = YES;
        [p.window close];
        p.window = nil;
    }
    pump();
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    end_program(p);
}

static void test_open_action_closes_the_window(void) {
    Program p = make_program(YES);
    __weak NSWindow *window = p.window;
    p.target.onAction = ^{
        [window close];
        NSApp.mainMenu = nil;
        pump(); /* a loop of the action's own: the popup goes for good in it */
    };
    click_bar(p, 0);
    go_to_row(p, 0, 0);
    click_row(p, 0, 0);
    ASSERT_TRUE(logged(@[ @"update File", @"open File", @"close File", @"do New" ]));
    ASSERT_TRUE(!p.window.isVisible);
    end_program(p);
}

static void test_open_menu_changes(void) {
    Program p = make_program(YES);
    click_bar(p, 0);
    CGFloat height = menu_of(p).menuViews[0].menuRect.size.height;
    add(p.file, @"Late", p.target);
    pump();
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_EQ((int)menu_of(p).menuViews[0].menuLayout.rows.count, 5);
    ASSERT_TRUE(menu_of(p).menuViews[0].menuRect.size.height > height);
    [g_told removeAllObjects];
    go_to_row(p, 0, 4);
    click_row(p, 0, 4);
    ASSERT_TRUE(logged(@[ @"close File", @"do Late" ]));
    /* the open menu leaves the bar */
    click_bar(p, 1);
    ASSERT_EQ(open_menus(p), 1);
    [NSApp.mainMenu removeItemAtIndex:1];
    pump();
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    /* another menu, or none */
    click_bar(p, 0);
    ASSERT_EQ(open_menus(p), 1);
    [g_told removeAllObjects];
    NSApp.mainMenu = nil;
    pump();
    ASSERT_TRUE(menu_of(p) == nil);
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    ASSERT_TRUE(logged(@[ @"close File" ]));
    end_program(p);
}

static void test_open_what_does_not_fit(void) {
    Program p = make_program(YES);
    for (int i = 0; i < 12; i++) {
        NSMenu *menu = add_menu(NSApp.mainMenu, [NSString stringWithFormat:@"Number %d", i], p.target);
        add(menu, @"Inside", p.target);
    }
    pump();
    NSArray<_CRModernMenuBarItem *> *items = menu_of(p).bar.barLayout.items;
    ASSERT_EQ((int)p.window.contentView.frame.size.width, 400); /* (the bar asks for no width) */
    ASSERT_TRUE(items.count < 14 && items.lastObject.item == nil);
    click_bar(p, (int)items.count - 1);
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_EQ((int)menu_of(p).menuViews[0].menuLayout.rows.count, 14 - ((int)items.count - 1));
    key(p, UserKeyDown);
    key(p, UserKeyRight);
    ASSERT_EQ(open_menus(p), 2);
    [g_told removeAllObjects];
    key(p, UserKeyReturn);
    ASSERT_TRUE([g_told containsObject:@"do Inside"]);
    end_program(p);
}

static void test_open_taller_than_the_screen(void) {
    Program p = make_program(YES);
    for (int i = 0; i < 100; i++) add(p.edit, [NSString stringWithFormat:@"Row %d", i], p.target);
    pump();
    click_bar(p, 1);
    pump();
    _CRModernMenuView *view = menu_of(p).menuViews[0];
    ASSERT_TRUE(view.menuLayout.maximumScrollOffset > 0.0);
    ASSERT_TRUE(view.menuRect.size.height <= NSScreen.mainScreen.frame.size.height);
    ASSERT_EQ((int)view.frame.size.height, (int)view.window.contentView.frame.size.height);
    go_to_row(p, 0, 2);
    NSPoint at = middle([view rectOfRow:2]);
    user_scroll(view, at);
    ASSERT_TRUE(view.scrollOffset > 0.0);
    key(p, UserKeyUp); /* from the row with the pointer */
    key(p, UserKeyEnd);
    key(p, UserKeyEscape);
    key(p, UserKeyEscape);
    end_program(p);
}

static void test_open_follows_the_appearance(void) {
    Program p = make_program(YES);
    ASSERT_TRUE(!menu_of(p).bar.dark);
    click_bar(p, 0);
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    BOOL bar = menu_of(p).bar.dark, menu = menu_of(p).menuViews.firstObject.dark;
    NSApp.appearance = nil;
    ASSERT_TRUE(bar && menu);
    ASSERT_TRUE(!menu_of(p).bar.dark);
    end_program(p);
}

static void test_open_style(void) {
    Program p = make_program(YES);
    BOOL can = [_CRPopupSession canBeTransparentInWindow:p.window];
    click_bar(p, 0);
    ASSERT_TRUE(menu_of(p).menuViews[0].menuLayout.style == (can ? _CRModernMenuStyleShadow : _CRModernMenuStylePlain));
    click_bar(p, 0);
    CRSetModernMenuTransparencyEnabled(NO);
    click_bar(p, 0);
    ASSERT_TRUE(menu_of(p).menuViews[0].menuLayout.style == _CRModernMenuStylePlain);
    ASSERT_TRUE(!menu_of(p).session.popups[0].transparent);
    end_program(p);
}

/* A theme with a high contrast comes, changes its colours, and goes again, each time with a menu open */
static void test_open_contrast_theme_changes(void) {
    static const CRThemeContrast black = { .text = { 1, 1, 1 }, .highlight = { 0, 1, 1 } };
    static const CRThemeContrast white = { .background = { 1, 1, 1 }, .highlight = { 0.2, 0, 0.4 } };
    Program p = make_program(YES);
    click_bar(p, 0);
    ASSERT_EQ(open_menus(p), 1);
    ASSERT_TRUE(menu_of(p).menuViews[0].menuLayout.style != _CRModernMenuStyleContrast);
    menu_of(p).bar.needsDisplay = NO;
    _CRModernMenuForceContrast(&black);
    int open = open_menus(p);
    BOOL session = [_CRPopupSession currentSession] != nil, bar = menu_of(p).bar.needsDisplay;
    pump();
    /* opaque, although transparency is asked for */
    click_bar(p, 0);
    int again = open_menus(p);
    _CRModernMenuView *view = menu_of(p).menuViews.firstObject;
    BOOL style = view.menuLayout.style == _CRModernMenuStyleContrast;
    BOOL transparent = menu_of(p).session.popups.firstObject.transparent;
    /* the open menu stays, and is drawn in the other colours */
    pump();
    view.needsDisplay = NO; /* (it only counts what is asked for) */
    _CRModernMenuForceContrast(&white);
    BOOL stays = menu_of(p).menuViews.firstObject == view, drawn = view.needsDisplay;
    _CRModernMenuForceContrast(NULL);
    int left = open_menus(p);
    pump();
    click_bar(p, 0);
    _CRModernMenuStyle last = menu_of(p).menuViews.firstObject.menuLayout.style;
    ASSERT_EQ(open, 0);
    ASSERT_TRUE(!session && bar);
    ASSERT_EQ(again, 1);
    ASSERT_TRUE(style && !transparent);
    ASSERT_TRUE(stays && drawn);
    ASSERT_EQ(left, 0);
    ASSERT_TRUE(last != _CRModernMenuStyleContrast);
    end_program(p);
}

#ifndef _WIN32
static double lightness(CRThemeRGB c) {
    const double part[3] = { c.r, c.g, c.b }, weight[3] = { 0.2126, 0.7152, 0.0722 };
    double sum = 0.05;
    for (int i = 0; i < 3; i++) {
        sum += weight[i] * (part[i] <= 0.04045 ? part[i] / 12.92 : pow((part[i] + 0.055) / 1.055, 2.4));
    }
    return sum;
}

static double ratio(CRThemeRGB a, CRThemeRGB b) {
    double x = lightness(a), y = lightness(b);
    return x > y ? x / y : y / x;
}

static gboolean theme_wait_over(gpointer over) {
    *(gboolean *)over = TRUE;
    return G_SOURCE_REMOVE;
}

/* As the user does it, or the desktop's setting for a high contrast (it comes as the name of the theme) */
static void take_theme(const char *name) {
    gboolean over = FALSE;
    g_object_set(gtk_settings_get_default(), "gtk-theme-name", name, NULL);
    g_timeout_add(200, theme_wait_over, &over);
    while (!over) g_main_context_iteration(NULL, TRUE);
}

static void check_contrast_of_the_theme(BOOL dark) {
    const CRTheme *theme = _crb_theme();
    const CRThemeContrast *c = &theme->contrast;
    ASSERT_TRUE(theme->hasContrast);
    ASSERT_TRUE((lightness(c->background) < 0.2) == dark);
    double ratios[] = { ratio(c->text, c->background), ratio(c->detail, c->background), ratio(c->highlightText, c->highlight),
                        ratio(c->fieldText, c->fieldBackground), ratio(c->disabled, c->background), ratio(c->border, c->background) };
    fprintf(stderr, "  text %.1f, detail %.1f, highlight %.1f, field %.1f, disabled %.1f, border %.1f\n", ratios[0], ratios[1],
            ratios[2], ratios[3], ratios[4], ratios[5]);
    /* (the theme's own: white on its blue is 5.3, a disabled text 3) */
    for (int i = 0; i < 4; i++) ASSERT_TRUE(ratios[i] >= 4.5);
    ASSERT_TRUE(ratios[4] >= 2.9 && ratios[5] >= 2.9);
    ASSERT_TRUE(ratio(c->highlight, c->background) >= 3);
}

static void test_open_contrast_theme_of_the_desktop(void) {
    Program p = make_program(YES);
    ASSERT_TRUE(!_CRModernMenuHasContrast());
    static const char *const names[] = { "HighContrast", "HighContrastInverse" };
    for (int i = 0; i < 2; i++) {
        take_theme("Adwaita");
        click_bar(p, 0);
        BOOL before = _CRModernMenuHasContrast();
        int open = open_menus(p);
        take_theme(names[i]);
        int left = open_menus(p);
        if (!g_current_test_failed) check_contrast_of_the_theme(i == 1);
        click_bar(p, 0);
        BOOL style = menu_of(p).menuViews.firstObject.menuLayout.style == _CRModernMenuStyleContrast;
        click_bar(p, 0);
        take_theme("Adwaita");
        BOOL after = _CRModernMenuHasContrast();
        if (g_current_test_failed) return;
        ASSERT_TRUE(!before && !after);
        ASSERT_EQ(open, 1);
        ASSERT_EQ(left, 0);
        ASSERT_TRUE(style);
    }
    end_program(p);
}
#endif

/* --- A menu without a bar --- */

static BOOL g_ran;
static int g_runDepth;

static void test_open_run_a_menu(void) {
    Program p = make_program(YES);
    NSView *view = p.window.contentView;
    __block int inside = 0;
    /* the user, once the loop runs */
    dispatch_async(dispatch_get_main_queue(), ^{
        _CRPopupSession *session = [_CRPopupSession currentSession];
        inside = (int)session.popups.count;
        UserKey keys[] = { UserKeyDown, UserKeyRight, UserKeyDown, UserKeyDown, UserKeyReturn };
        for (int i = 0; i < 5; i++) key(p, keys[i]);
    });
    p.target.onAction = ^{ g_runDepth = [_CRPopupSession currentSession] ? 1 : 0; };
    g_runDepth = -1;
    _CRContextMenuRun(p.file, ^{
        _CRModernMenuOpening opening = { CRPopupSideAtPoint, 0, YES, 0.0, 0 };
        g_ran = _CRModernMenuRun(p.file, view, NSMakeRect(50, 50, 0, 0), opening);
    });
    ASSERT_TRUE(g_ran);
    ASSERT_EQ(inside, 1);
    ASSERT_EQ(g_runDepth, 0);
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    ASSERT_TRUE([g_told containsObject:@"open With"] && [g_told containsObject:@"close With"]);
    ASSERT_STR_EQ(g_told.lastObject.UTF8String, "do Two");
    ASSERT_STR_EQ(g_told[g_told.count - 2].UTF8String, "close File");
    NSUInteger opened = 0;
    for (NSString *line in g_told) opened += [line isEqualToString:@"open File"];
    ASSERT_EQ((int)opened, 1);
    /* an empty one */
    _CRModernMenuOpening opening = { CRPopupSideAtPoint, 0, NO, 0.0, 0 };
    ASSERT_TRUE(!_CRModernMenuRun([[NSMenu alloc] initWithTitle:@""], view, NSZeroRect, opening));
    end_program(p);
}

/* In the same turn of the event loop in which the menu before it was closed: by the user, and by the action of a row of it */
static void test_open_right_after_another(void) {
    Program p = make_program(YES);
    click_bar(p, 0);
    click_row(p, 0, 0);
    ASSERT_EQ(open_menus(p), 0);
    click_bar(p, 1);
    ASSERT_EQ(open_menus(p), 1);
    pump();
    ASSERT_EQ(open_menus(p), 1);
    click_row(p, 0, 0);
    ASSERT_TRUE(logged(@[ @"update File", @"open File", @"close File", @"do New", @"update Edit", @"open Edit", @"close Edit",
                          @"do Copy" ]));
    pump();

    NSView *view = p.window.contentView;
    __block int first = -1, later = -1;
    p.target.onAction = ^{
        p.target.onAction = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            first = (int)[_CRPopupSession currentSession].popups.count;
            pump();
            later = (int)[_CRPopupSession currentSession].popups.count;
            key(p, UserKeyDown);
            key(p, UserKeyReturn);
            [[_CRPopupSession currentSession] end];
        });
        _CRContextMenuRun(p.edit, ^{
            _CRModernMenuOpening opening = { CRPopupSideAtPoint, 0, YES, 0.0, 0 };
            g_ran = _CRModernMenuRun(p.edit, view, NSMakeRect(50, 50, 0, 0), opening);
        });
    };
    g_ran = NO;
    click_bar(p, 0);
    click_row(p, 0, 0);
    ASSERT_TRUE(g_ran);
    ASSERT_EQ(first, 1);
    ASSERT_EQ(later, 1);
    ASSERT_STR_EQ(g_told.lastObject.UTF8String, "do Copy");
    end_program(p);
}

/* How high the first row of each open menu is */
static NSArray<NSNumber *> *row_heights(void) {
    NSMutableArray<NSNumber *> *heights = [NSMutableArray array];
    for (_CRPopupWindow *popup in [_CRPopupSession currentSession].popups) {
        [heights addObject:@((int)[(_CRModernMenuView *)popup.contentView rectOfRow:0].size.height)];
    }
    return heights;
}

/* File and, in it, With and Deep, as a menu without a bar */
static NSArray<NSNumber *> *heights_in_a_context_menu(Program p) {
    __block NSArray<NSNumber *> *heights = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        UserKey keys[] = { UserKeyDown, UserKeyRight, UserKeyDown, UserKeyRight };
        for (int i = 0; i < 4; i++) key(p, keys[i]);
        heights = row_heights();
        for (int i = 0; i < 3; i++) key(p, UserKeyEscape);
    });
    NSView *view = p.window.contentView;
    _CRContextMenuRun(p.file, ^{
        _CRModernMenuOpening opening = { CRPopupSideAtPoint, 0, YES, 0.0, 0 };
        _CRModernMenuRun(p.file, view, NSMakeRect(50, 50, 0, 0), opening);
    });
    return heights;
}

static void test_open_font_of_the_menu(void) {
    Program p = make_program(YES);
    ASSERT_TRUE([heights_in_a_context_menu(p) isEqual:(@[ @26, @26, @26 ])]);
    /* the submenus have the size too */
    p.file.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    ASSERT_TRUE([heights_in_a_context_menu(p) isEqual:(@[ @24, @24, @24 ])]); /* (the least height of a row) */
    /* but not one with a font of its own, nor what is in that */
    p.with.font = [NSFont menuFontOfSize:26];
    ASSERT_TRUE([heights_in_a_context_menu(p) isEqual:(@[ @24, @52, @52 ])]);
    p.with.font = [NSFont menuFontOfSize:0];
    ASSERT_TRUE([heights_in_a_context_menu(p) isEqual:(@[ @24, @26, @26 ])]);
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    /* the bar and its menus keep the default, also with the same menus */
    p.with.font = nil;
    NSApp.mainMenu.font = [NSFont systemFontOfSize:26];
    pump();
    ASSERT_EQ((int)menu_of(p).bar.frame.size.height, 28);
    click_bar(p, 0);
    key(p, UserKeyDown);
    key(p, UserKeyDown);
    key(p, UserKeyRight);
    ASSERT_TRUE([row_heights() isEqual:(@[ @26, @26 ])]);
    /* also when they change while they are open */
    add(p.file, @"Late", p.target);
    pump();
    ASSERT_EQ([row_heights().firstObject intValue], 26);
    end_program(p);
}

#else

static void test_open_without_popup_windows(void) {
    Program p = make_program(YES);
    ASSERT_TRUE(!_CRModernMenusInUse());
    ASSERT_TRUE([p.window _modernMenu] == nil);
    end_program(p);
}

#endif /* HAS_POPUPS */

void run_modern_open_tests(void) {
    RUN_TEST(test_open_switched_off);
#ifdef HAS_POPUPS
    RUN_TEST(test_open_bar_in_the_window);
#ifndef _WIN32
    RUN_TEST(test_open_bar_below_a_title_bar_is_painted);
#endif
    RUN_TEST(test_open_bar_comes_and_goes);
    RUN_TEST(test_open_bar_keeps_the_toolbar_and_a_new_content);
    RUN_TEST(test_open_by_a_press);
    RUN_TEST(test_open_changes_to_the_next_item);
    RUN_TEST(test_open_performs_after_closing);
    RUN_TEST(test_open_submenu_after_the_delay);
    RUN_TEST(test_open_one_item_is_highlighted);
    RUN_TEST(test_open_press_outside);
    RUN_TEST(test_open_by_f10_and_arrows);
    RUN_TEST(test_open_by_alt);
    RUN_TEST(test_open_key_equivalents_work);
    RUN_TEST(test_open_key_equivalent_with_a_menu_open);
    RUN_TEST(test_open_key_equivalents_in_the_bar);
    RUN_TEST(test_open_search_with_a_menu_open);
    RUN_TEST(test_open_alternate_item);
    RUN_TEST(test_open_ends_with_the_activation);
    RUN_TEST(test_open_ends_with_the_window);
    RUN_TEST(test_open_action_closes_the_window);
    RUN_TEST(test_open_menu_changes);
    RUN_TEST(test_open_what_does_not_fit);
    RUN_TEST(test_open_taller_than_the_screen);
    RUN_TEST(test_open_follows_the_appearance);
    RUN_TEST(test_open_style);
    RUN_TEST(test_open_contrast_theme_changes);
#ifndef _WIN32
    RUN_TEST(test_open_contrast_theme_of_the_desktop);
#endif
    RUN_TEST(test_open_run_a_menu);
    RUN_TEST(test_open_right_after_another);
    RUN_TEST(test_open_font_of_the_menu);
#else
    RUN_TEST(test_open_without_popup_windows);
#endif
}
