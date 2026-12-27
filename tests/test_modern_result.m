/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The menus which show where a result of the search in the Help menu is, and the arrow at its row (_CRModernMenuResult.h,
 * _CRModernMenuController.h): which menus open, when, what they show and tell their delegates, what closes them, and the
 * pointer in them. The events are those of the user (menu_events.h), the clock is the test's. Suite "modernresult", on
 * Windows "modern_result"; where the menus are is tested in test_modern_layout.m. Nothing with GTK 4, which has no popup
 * windows.
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "test_harness.h"
#include "menu_events.h"
#ifndef _WIN32
#include "gtk_quiet_pump.h"
#endif
#import "../ApeKitten/AppKit/_CRAppKitInternal.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuController.h"
#import "../ApeKitten/AppKit/_CRModernMenuMetrics.h"

#ifdef HAS_POPUPS

#ifdef _WIN32
static void pump(void) { menu_pump(); }
#else
static void pump(void) { cr_test_pump_steps_until_quiet(40, 1000); }
#endif

/* --- The program --- */

static NSMutableArray<NSString *> *g_told;
static void (*g_fill)(NSMenu *menu); /* what the delegate does with a menu which opens */

@interface CRResultTestTarget : NSObject <NSMenuDelegate>
@end
@implementation CRResultTestTarget
- (void)act:(NSMenuItem *)sender {
    [g_told addObject:[@"do " stringByAppendingString:sender.title]];
    if ([_CRPopupSession currentSession]) [g_told addObject:@"(a session is open)"];
}
- (BOOL)validateMenuItem:(NSMenuItem *)item { return ![item.title hasSuffix:@"off"]; }
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [g_told addObject:[@"update " stringByAppendingString:menu.title]];
    if (g_fill) g_fill(menu);
}
- (void)menuWillOpen:(NSMenu *)menu { [g_told addObject:[@"open " stringByAppendingString:menu.title]]; }
- (void)menuDidClose:(NSMenu *)menu { [g_told addObject:[@"close " stringByAppendingString:menu.title]]; }
@end

typedef struct {
    NSWindow *window;
    NSMenu *file, *outer, *middle, *inner, *edit, *many;
    CRResultTestTarget *target;
} Program;

static NSTimeInterval test_clock(void) { return 100.0; }
static BOOL g_opaque; /* the next programs have the menus without transparency */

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

/* File: New, Outer > Middle > Inner > (Before, Zebra), Xylo off;  Edit: Copy, Quick, Quiet, Many > (Row 0 ... Row 99);  Help */
static Program make_program(CGFloat x, CGFloat fromTop) {
    render_prepare_colours();
    g_told = [NSMutableArray array];
    _CRModernMenuResetForTests(-1);
    CRSetModernMenusEnabled(YES);
    CRSetModernMenuTransparencyEnabled(!g_opaque);
    _CRModernMenuClock = test_clock;
    Program p;
    p.target = [[CRResultTestTarget alloc] init];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    p.file = add_menu(main, @"File", p.target);
    add(p.file, @"New", p.target);
    p.outer = add_menu(p.file, @"Outer", p.target);
    p.middle = add_menu(p.outer, @"Middle", p.target);
    p.inner = add_menu(p.middle, @"Inner", p.target);
    add(p.inner, @"Before", p.target);
    add(p.inner, @"Zebra", p.target);
    add(p.file, @"Xylo off", p.target);
    p.edit = add_menu(main, @"Edit", p.target);
    add(p.edit, @"Copy", p.target);
    add(p.edit, @"Quick", p.target);
    add(p.edit, @"Quiet", p.target);
    p.many = add_menu(p.edit, @"Many", p.target);
    for (int i = 0; i < 100; i++) add(p.many, [NSString stringWithFormat:@"Row %d", i], p.target);
    NSMenu *help = add_menu(main, @"Help", nil);
    add(help, @"Contents", p.target);
    NSApp.mainMenu = main;
    NSApp.helpMenu = help;
    p.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 200)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    p.window.releasedWhenClosed = NO;
    [p.window setFrameTopLeftPoint:NSMakePoint(x, NSMaxY(NSScreen.mainScreen.frame) - fromTop)];
    render_make_key(p.window);
    pump();
    return p;
}

static void end_program(Program p) {
    [p.window close];
    NSApp.helpMenu = nil;
    NSApp.mainMenu = nil;
    pump();
    _CRModernMenuClock = NULL;
    _CRModernMenuResetForTests(-1);
}

static _CRModernMenuController *menu_of(Program p) { return [p.window _modernMenu]; }
static _CRModernMenuView *results_of(Program p) { return menu_of(p).menuViews.firstObject; }
static NSArray<_CRModernMenuView *> *shown(Program p) { return menu_of(p).shownResult.menuViews; }
static NSView *marker(Program p) { return menu_of(p).shownResult.markerView; }
static NSString *text_of(Program p) { return menu_of(p).search.bar.field.stringValue; }

static NSString *title_of(_CRModernMenuView *view, NSInteger row) {
    NSArray<_CRModernMenuRow *> *rows = view.menuLayout.rows;
    return row >= 0 && row < (NSInteger)rows.count ? rows[(NSUInteger)row].title : @"";
}

static BOOL logged(NSArray<NSString *> *wanted) {
    BOOL same = [g_told isEqual:wanted];
    if (!same) fprintf(stderr, "  got: %s\n", [g_told componentsJoinedByString:@", "].UTF8String);
    [g_told removeAllObjects];
    return same;
}

/* --- The user --- */

static NSPoint middle(NSRect r) { return NSMakePoint(floor(NSMidX(r)), floor(NSMidY(r))); }

static void point_at(NSView *view, NSPoint at) {
    user_act(view, NSMakePoint(at.x - 1, at.y), MOVE, 0);
    user_act(view, at, MOVE, 0);
}

static void click_at(NSView *view, NSPoint at) {
    point_at(view, at);
    user_act(view, at, DOWN, 1);
    user_act(view, at, UP, 1);
}

static void point_at_row(_CRModernMenuView *view, NSInteger row) { point_at(view, middle([view rectOfRow:row])); }

static void key(Program p, UserKey k) { user_key(p.window, k, 0); }

static void type(Program p, const char *text) {
    for (; *text; text++) user_type(p.window, *text);
    pump();
}

/* The Help menu is open and has the results of the text; nothing is told yet */
static Program search_at(const char *text, CGFloat x, CGFloat fromTop) {
    Program p = make_program(x, fromTop);
    _CRModernMenuBarView *bar = menu_of(p).bar;
    click_at(bar, middle(bar.barLayout.items[2].frame));
    pump();
    type(p, text);
    [g_told removeAllObjects];
    return p;
}

static Program search(const char *text) { return search_at(text, 100, 40); }

static void down(Program p) {
    key(p, UserKeyDown);
    pump();
}

/* --- Where they are --- */

/* What is seen of a view, on the screen, Y down */
static NSRect on_screen(NSView *view, NSRect rect) {
    int x = 0, y = 0;
#ifdef _WIN32
    int dx = 0, dy = 0;
    window_origin(view.window, &x, &y); /* (the scale is 1) */
    _cr_win32_view_origin(_cr_win32_view([view _peer]), &dx, &dy);
    dx += (int)rect.origin.x;
    dy += (int)rect.origin.y;
#else
    GtkWidget *w = [view _gtkWidget], *top = gtk_widget_get_toplevel(w);
    double dx = 0, dy = 0;
    gdk_window_get_origin(gtk_widget_get_window(top), &x, &y);
    _cr_gtk_translate_point(w, top, rect.origin.x, rect.origin.y, &dx, &dy);
#endif
    return NSMakeRect(x + dx, y + dy, rect.size.width, rect.size.height);
}
static NSRect menu_on_screen(_CRModernMenuView *view) { return on_screen(view, view.menuRect); }

static void print_rect(const char *name, NSRect r) {
    fprintf(stderr, "  got: %s %g %g, %g x %g\n", name, r.origin.x, r.origin.y, r.size.width, r.size.height);
}

/* No menu covers the one with the results, the arrow is at the edge of the last menu and in the middle of the row */
static BOOL well_placed(Program p) {
    NSRect results = menu_on_screen(results_of(p));
    NSRect screen = NSScreen.mainScreen.frame;
    for (_CRModernMenuView *view in shown(p)) {
        NSRect menu = menu_on_screen(view);
        if (!NSIsEmptyRect(NSIntersectionRect(menu, results)) || !NSContainsRect(screen, menu)) {
            print_rect("menu", menu);
            print_rect("results", results);
            return NO;
        }
    }
    _CRModernMenuView *last = shown(p).lastObject;
    NSInteger row = -1, index = 0;
    for (_CRModernMenuRow *each in last.menuLayout.rows) {
        if (each.item == menu_of(p).shownResult.result.item) row = index;
        index++;
    }
    if (row < 0 || !marker(p)) return NO;
    NSRect arrow = on_screen(marker(p), marker(p).bounds), at = on_screen(last, [last rectOfRow:row]);
    CGFloat edge = MIN(NSMaxX(menu_on_screen(last)) - CR_MM_MARKER_OVERLAP, NSMaxX(screen) - CR_MM_MARKER_WIDTH);
    if (fabs(NSMidY(arrow) - NSMidY(at)) <= 1.0 && fabs(NSMinX(arrow) - edge) <= 1.0) return YES;
    print_rect("arrow", arrow);
    print_rect("row", at);
    return NO;
}

/* --- Showing a result --- */

static void test_result_three_menus_deep(void) {
    Program p = search("zeb");
    ASSERT_EQ((int)shown(p).count, 0); /* none is chosen */
    down(p);
    ASSERT_EQ((int)shown(p).count, 4);
    ASSERT_TRUE(logged(@[ @"update File", @"open File", @"update Outer", @"open Outer", @"update Middle", @"open Middle",
                          @"update Inner", @"open Inner" ]));
    NSArray<NSString *> *path = @[ @"Outer", @"Middle", @"Inner" ];
    for (NSUInteger i = 0; i < 3; i++) {
        ASSERT_TRUE([title_of(shown(p)[i], shown(p)[i].openRow) isEqualToString:path[i]]);
    }
    ASSERT_STR_EQ(title_of(shown(p)[3], shown(p)[3].highlightedRow).UTF8String, "Zebra");
    ASSERT_TRUE(well_placed(p));
    /* the keyboard is not in these menus */
    for (NSUInteger i = 0; i < 3; i++) ASSERT_EQ(shown(p)[i].inactiveRow, shown(p)[i].openRow);
    ASSERT_EQ(shown(p)[3].inactiveRow, shown(p)[3].highlightedRow);
    ASSERT_EQ(results_of(p).inactiveRow, -1);
    /* both items of the bar look open, and the menu with the results is as it was */
    ASSERT_EQ((int)menu_of(p).bar.resultItem, 0);
    ASSERT_EQ((int)menu_of(p).bar.openItem, 2);
    ASSERT_EQ((int)menu_of(p).menuViews.count, 1);
    ASSERT_EQ((int)results_of(p).focusedRow, 1);
    end_program(p);
}

static void test_result_return_performs_it(void) {
    Program p = search("zeb");
    down(p);
    [g_told removeAllObjects];
    key(p, UserKeyReturn);
    pump();
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    ASSERT_TRUE(logged(@[ @"close Inner", @"close Middle", @"close Outer", @"close File", @"do Zebra" ]));
    ASSERT_EQ((int)menu_of(p).bar.resultItem, -1);
    end_program(p);
}

static void test_result_which_is_disabled(void) {
    Program p = search("xyl");
    down(p);
    ASSERT_EQ((int)shown(p).count, 1);
    _CRModernMenuView *view = shown(p)[0];
    ASSERT_STR_EQ(title_of(view, view.highlightedRow).UTF8String, "Xylo off");
    ASSERT_TRUE(!view.menuLayout.rows[(NSUInteger)view.highlightedRow].selectable); /* so it is drawn without a highlight */
    ASSERT_TRUE(well_placed(p));
    end_program(p);
}

static void test_result_which_opens_a_submenu(void) {
    Program p = search("mid");
    down(p);
    ASSERT_EQ((int)shown(p).count, 2);
    ASSERT_STR_EQ(title_of(shown(p)[1], shown(p)[1].highlightedRow).UTF8String, "Middle");
    ASSERT_TRUE(well_placed(p));
    ASSERT_TRUE(logged(@[ @"update File", @"open File", @"update Outer", @"open Outer" ]));
    /* Return opens it at the result, as without all this */
    key(p, UserKeyReturn);
    pump();
    ASSERT_EQ((int)shown(p).count, 0);
    ASSERT_EQ((int)menu_of(p).menuViews.count, 2);
    ASSERT_TRUE(logged(@[ @"close Outer", @"close File", @"update Middle", @"open Middle" ]));
    /* and back at the result the menus come again */
    key(p, UserKeyLeft);
    pump();
    ASSERT_EQ((int)menu_of(p).menuViews.count, 1);
    ASSERT_EQ((int)shown(p).count, 2);
    end_program(p);
}

static void test_result_in_a_menu_longer_than_the_screen(void) {
    Program p = search("row 77");
    down(p);
    ASSERT_EQ((int)shown(p).count, 2);
    _CRModernMenuView *view = shown(p)[1];
    ASSERT_TRUE(view.scrollOffset > 0.0);
    NSRect rows = NSOffsetRect(view.menuLayout.visibleRowsRect, view.menuRect.origin.x, view.menuRect.origin.y);
    ASSERT_TRUE(NSContainsRect(rows, [view rectOfRow:77]));
    ASSERT_TRUE(well_placed(p));
    /* the wheel moves the rows and the arrow with them, until the row is gone */
    NSRect before = marker(p).frame;
    CGFloat offset = view.scrollOffset;
    NSPoint at = middle(view.menuRect);
    user_scroll(view, at);
    ASSERT_TRUE(view.scrollOffset > offset && marker(p) != nil && marker(p).frame.origin.y < before.origin.y);
    for (int i = 0; i < 60; i++) user_scroll_by(view, at, -1);
    ASSERT_TRUE(view.scrollOffset == 0.0 && marker(p) == nil);
    end_program(p);
}

static void test_result_beside_the_results_and_above_the_bar(void) {
    CGFloat width = NSScreen.mainScreen.frame.size.width, height = NSScreen.mainScreen.frame.size.height;
    /* room to the left, none to the right, partly off the screen, and at the lower edge */
    const NSPoint places[] = { { width - 500, 40 }, { width - 330, 40 }, { -60, 40 }, { 100, height - 100 }, { width - 500, height - 100 } };
    for (size_t i = 0; i < sizeof(places) / sizeof(places[0]); i++) {
        Program p = search_at("zeb", places[i].x, places[i].y);
        down(p);
        ASSERT_EQ((int)shown(p).count, 4);
        ASSERT_TRUE(well_placed(p));
        BOOL above = menu_of(p).session.popups[0].placement.above;
        ASSERT_EQ((int)above, (int)(i >= 3));
        NSRect bar = on_screen(menu_of(p).bar, menu_of(p).bar.bounds), first = menu_on_screen(shown(p)[0]);
        ASSERT_EQ((int)(above ? NSMaxY(first) : NSMinY(first)), (int)(above ? NSMinY(bar) : NSMaxY(bar)));
        end_program(p);
    }
}

/* A title which needs the whole width of the screen is cut, instead of nothing being shown */
static void test_result_in_a_menu_wider_than_the_room(void) {
    Program p = make_program(100, 40);
    NSMutableString *title = [NSMutableString stringWithString:@"Vast"];
    for (int i = 0; i < 60; i++) [title appendString:@" and wide"];
    add(p.edit, title, p.target);
    pump();
    _CRModernMenuBarView *bar = menu_of(p).bar;
    click_at(bar, middle(bar.barLayout.items[2].frame));
    type(p, "quick");
    down(p);
    ASSERT_EQ((int)shown(p).count, 1);
    ASSERT_TRUE(well_placed(p));
    end_program(p);
}

/* --- Another result --- */

static void test_result_in_the_same_menu(void) {
    Program p = search("qui");
    down(p);
    ASSERT_TRUE(logged(@[ @"update Edit", @"open Edit" ]));
    _CRModernMenuView *view = shown(p)[0];
    NSWindow *window = view.window;
    NSRect arrow = marker(p).frame;
    down(p);
    ASSERT_TRUE(shown(p).count == 1 && shown(p)[0] == view && view.window == window && window != nil);
    ASSERT_STR_EQ(title_of(view, view.highlightedRow).UTF8String, "Quiet");
    ASSERT_TRUE(marker(p).frame.origin.y > arrow.origin.y);
    ASSERT_TRUE(logged(@[]));
    end_program(p);
}

static void test_result_in_another_menu(void) {
    Program p = search("o"); /* Outer, Outer > Middle > ..., Xylo off, ... */
    down(p);
    _CRModernMenuView *file = shown(p)[0];
    ASSERT_EQ((int)shown(p).count, 1);
    ASSERT_STR_EQ(title_of(file, file.highlightedRow).UTF8String, "Outer");
    [g_told removeAllObjects];
    down(p); /* Middle: File stays open */
    ASSERT_EQ((int)shown(p).count, 2);
    ASSERT_TRUE(shown(p)[0] == file && file.highlightedRow == -1);
    ASSERT_STR_EQ(title_of(file, file.openRow).UTF8String, "Outer");
    ASSERT_TRUE(logged(@[ @"update Outer", @"open Outer" ]));
    /* back to the field: nothing is chosen */
    key(p, UserKeyUp);
    key(p, UserKeyUp);
    pump();
    ASSERT_EQ((int)shown(p).count, 0);
    ASSERT_TRUE(logged(@[ @"close Outer", @"close File" ]));
    end_program(p);
}

/* --- What closes them --- */

static void test_result_typing_closes(void) {
    Program p = search("ze");
    down(p);
    ASSERT_EQ((int)shown(p).count, 4);
    [g_told removeAllObjects];
    type(p, "b"); /* the field has the keyboard */
    ASSERT_STR_EQ(text_of(p).UTF8String, "zeb");
    ASSERT_EQ((int)shown(p).count, 0);
    ASSERT_TRUE(menu_of(p).session.pieces.count == 0 && menu_of(p).bar.resultItem == -1);
    ASSERT_EQ((int)results_of(p).menuLayout.rows.count, 2);
    ASSERT_TRUE(results_of(p).focusedRow <= 0);
    ASSERT_TRUE(logged(@[ @"close Inner", @"close Middle", @"close Outer", @"close File" ]));
    down(p);
    ASSERT_EQ((int)shown(p).count, 4);
    end_program(p);
}

static void test_result_escape_twice(void) {
    Program p = search("zeb");
    down(p);
    key(p, UserKeyEscape);
    pump();
    ASSERT_EQ((int)shown(p).count, 0);
    ASSERT_EQ((int)menu_of(p).menuViews.count, 1);
    ASSERT_STR_EQ(text_of(p).UTF8String, "");
    key(p, UserKeyEscape);
    pump();
    ASSERT_EQ((int)menu_of(p).menuViews.count, 0);
    end_program(p);
}

static void test_result_the_program_changes_the_menus(void) {
    Program p = search("zeb");
    down(p);
    [p.inner insertItemWithTitle:@"First" action:NULL keyEquivalent:@"" atIndex:0];
    pump();
    ASSERT_EQ((int)shown(p).count, 4);
    ASSERT_EQ((int)shown(p)[3].menuLayout.rows.count, 3);
    ASSERT_STR_EQ(title_of(shown(p)[3], shown(p)[3].highlightedRow).UTF8String, "Zebra");
    ASSERT_TRUE(well_placed(p));
    [p.inner removeItemAtIndex:2];
    pump();
    ASSERT_EQ((int)shown(p).count, 0);
    ASSERT_EQ((int)menu_of(p).menuViews.count, 1);
    end_program(p);
}

/* Outer, Middle and Inner are filled when they open, with new items and new submenus each time */
static void fill_anew(NSMenu *menu) {
    NSArray<NSString *> *titles = @[ @"Outer", @"Middle", @"Inner" ];
    NSUInteger index = [titles indexOfObject:menu.title];
    if (index == NSNotFound) return;
    [menu removeAllItems];
    if (index < 2) {
        add_menu(menu, titles[index + 1], menu.delegate);
    } else {
        add(menu, @"  Before", menu.delegate);
        add(menu, @"  Zebra", menu.delegate);
        add(menu, @"  Zeppelin", menu.delegate);
    }
}

static void test_result_in_menus_filled_when_they_open(void) {
    g_fill = fill_anew;
    Program p = search("zeb");
    down(p);
    ASSERT_EQ((int)shown(p).count, 4);
    ASSERT_STR_EQ(title_of(shown(p)[3], shown(p)[3].highlightedRow).UTF8String, "  Zebra");
    ASSERT_TRUE(well_placed(p));
    /* the program fills one again while it is shown: another submenu is there now */
    fill_anew(p.outer);
    pump();
    ASSERT_EQ((int)shown(p).count, 0);
    end_program(p);

    /* from one result to another, and performing it */
    p = search("ze");
    down(p);
    ASSERT_EQ((int)shown(p).count, 4);
    down(p);
    ASSERT_EQ((int)shown(p).count, 4);
    ASSERT_STR_EQ(title_of(shown(p)[3], shown(p)[3].highlightedRow).UTF8String, "  Zeppelin");
    key(p, UserKeyReturn);
    pump();
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    ASSERT_STR_EQ(g_told.lastObject.UTF8String, "do   Zeppelin");
    end_program(p);
    g_fill = NULL;
}

/* --- The pointer --- */

static void test_result_under_the_pointer(void) {
    Program p = search("qui");
    ASSERT_TRUE(menu_of(p).timerTime < 0.0);
    point_at_row(results_of(p), 1);
    ASSERT_EQ((int)shown(p).count, 0);
    ASSERT_TRUE(fabs(menu_of(p).timerTime - 100.4) < 1e-6);
    [menu_of(p) timerFired];
    pump();
    ASSERT_EQ((int)shown(p).count, 1);
    ASSERT_TRUE(menu_of(p).timerTime < 0.0);
    ASSERT_STR_EQ(title_of(shown(p)[0], shown(p)[0].highlightedRow).UTF8String, "Quick");
    /* another one: the first one is shown until its time has come */
    point_at_row(results_of(p), 2);
    ASSERT_STR_EQ(title_of(shown(p)[0], shown(p)[0].highlightedRow).UTF8String, "Quick");
    [menu_of(p) timerFired];
    pump();
    ASSERT_STR_EQ(title_of(shown(p)[0], shown(p)[0].highlightedRow).UTF8String, "Quiet");
    end_program(p);
}

static void test_result_with_a_submenu_under_the_pointer(void) {
    Program p = search("mid");
    point_at_row(results_of(p), 1);
    [menu_of(p) timerFired];
    pump();
    ASSERT_EQ((int)menu_of(p).menuViews.count, 1); /* its submenu stays closed */
    ASSERT_EQ((int)shown(p).count, 2);
    ASSERT_TRUE(menu_of(p).timerTime < 0.0);
    end_program(p);
}

static void test_result_pointer_goes_into_the_menus(void) {
    Program p = search("qui");
    down(p);
    down(p); /* Quiet */
    _CRModernMenuView *view = shown(p)[0];
    NSView *arrow = marker(p);
    /* across another result */
    point_at_row(results_of(p), 1);
    ASSERT_TRUE(menu_of(p).timerTime > 0.0);
    point_at_row(view, 0);
    ASSERT_TRUE(menu_of(p).timerTime < 0.0);
    ASSERT_TRUE(shown(p)[0] == view && marker(p) == arrow);
    ASSERT_STR_EQ(title_of(view, view.highlightedRow).UTF8String, "Copy");
    ASSERT_EQ((int)results_of(p).highlightedRow, 2); /* the result stays chosen */
    /* and out again */
    point_at(results_of(p), NSMakePoint(NSMidX(results_of(p).menuRect), 12));
    ASSERT_STR_EQ(title_of(view, view.highlightedRow).UTF8String, "Quiet");
    ASSERT_EQ(view.inactiveRow, view.highlightedRow);
    ASSERT_EQ((int)shown(p).count, 1);
    /* a click performs the row under the pointer, so that looks active, also when it is the result */
    NSInteger quiet = view.highlightedRow;
    point_at_row(view, quiet);
    ASSERT_EQ(view.highlightedRow, quiet);
    ASSERT_EQ(view.inactiveRow, -1);
    [g_told removeAllObjects];
    key(p, UserKeyReturn);
    pump();
    ASSERT_TRUE(logged(@[ @"close Edit", @"do Quiet" ]));
    end_program(p);
}

static void test_result_click_in_the_menus(void) {
    /* a disabled row and one with a submenu do nothing */
    Program p = search("xyl");
    down(p);
    [g_told removeAllObjects];
    click_at(shown(p)[0], middle([shown(p)[0] rectOfRow:2]));
    click_at(shown(p)[0], middle([shown(p)[0] rectOfRow:1]));
    pump();
    ASSERT_EQ((int)shown(p).count, 1);
    ASSERT_TRUE(logged(@[]));
    end_program(p);

    p = search("zeb");
    down(p);
    [g_told removeAllObjects];
    click_at(shown(p)[3], middle([shown(p)[3] rectOfRow:0]));
    pump();
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    ASSERT_TRUE(logged(@[ @"close Inner", @"close Middle", @"close Outer", @"close File", @"do Before" ]));
    end_program(p);
}

/* Press in one view, release in another */
static void drag_with(unsigned button, NSView *from, NSPoint start, NSView *to, NSPoint end) {
    point_at(from, start);
    user_act(from, start, DOWN, button);
    user_act(to, NSMakePoint(end.x + 3, end.y), MOVE, button);
    user_act(to, end, MOVE, button);
    user_act(to, end, UP, button);
    pump();
}

static void drag_from(NSView *from, NSPoint start, NSView *to, NSPoint end) { drag_with(1, from, start, to, end); }

/* The menus with the results and those of a result are one for a button which is held */
static void test_result_release_on_another_row(void) {
    /* 0: within the menus of the result, 1: from the results into them, 2: from them to a result */
    for (int way = 0; way < 3; way++) {
        Program p = search("qui");
        down(p);
        _CRModernMenuView *edit = shown(p)[0], *results = results_of(p);
        [g_told removeAllObjects];
        _CRModernMenuView *from = way == 1 ? results : edit, *to = way == 2 ? results : edit;
        drag_from(from, middle([from rectOfRow:way == 1 ? 1 : 0]), to, middle([to rectOfRow:2]));
        ASSERT_TRUE([_CRPopupSession currentSession] == nil);
        ASSERT_TRUE([g_told.lastObject isEqualToString:@"do Quiet"]);
        end_program(p);
    }
}

/* The right button does the same, a release beside all menus closes them, and one on a disabled row leaves them */
static void test_result_right_button_and_release_outside(void) {
    for (unsigned button = 1; button <= 3; button += 2) {
        for (int from = 0; from < 2; from++) {
            Program p = search("qui");
            down(p);
            _CRModernMenuView *start = from ? results_of(p) : shown(p)[0];
            [g_told removeAllObjects];
            NSView *content = p.window.contentView;
            /* (below the menus) */
            drag_with(button, start, middle([start rectOfRow:from]), content, NSMakePoint(30, content.bounds.size.height - 10));
            ASSERT_TRUE([_CRPopupSession currentSession] == nil);
            for (NSString *line in g_told) ASSERT_TRUE(![line hasPrefix:@"do "]);
            end_program(p);
        }
        Program p = search("xyl");
        down(p);
        _CRModernMenuView *file = shown(p)[0];
        [g_told removeAllObjects];
        drag_with(button, file, middle([file rectOfRow:0]), file, middle([file rectOfRow:2])); /* Xylo is disabled */
        ASSERT_EQ((int)shown(p).count, 1);
        ASSERT_TRUE(logged(@[]));
        drag_with(button, file, middle([file rectOfRow:0]), file, middle([file rectOfRow:0]));
        ASSERT_TRUE([_CRPopupSession currentSession] == nil);
        ASSERT_TRUE([g_told.lastObject isEqualToString:@"do New"]);
        end_program(p);
    }
}

/* Text of the field is selected, and the button goes up over a row: nothing, and the next click is one again */
static void test_result_selecting_text_performs_nothing(void) {
    for (int over = 0; over < 2; over++) {
        Program p = search("qui");
        down(p);
        _CRModernMenuView *edit = shown(p)[0], *results = results_of(p);
        NSView *field = menu_of(p).search.bar.field;
        [g_told removeAllObjects];
        _CRModernMenuView *to = over ? results : edit;
        drag_from(field, middle(field.bounds), to, middle([to rectOfRow:over ? 1 : 0]));
        ASSERT_TRUE([_CRPopupSession currentSession] != nil);
        for (NSString *line in g_told) ASSERT_TRUE(![line hasPrefix:@"do "]);
        click_at(results, middle([results rectOfRow:1]));
        pump();
        ASSERT_TRUE([_CRPopupSession currentSession] == nil);
        ASSERT_TRUE([g_told.lastObject isEqualToString:@"do Quick"]);
        end_program(p);
    }
}

/* --- The view of an item in these menus --- */

@interface CRResultTestView : NSView {
@public
    BOOL closes;
}
@end
@implementation CRResultTestView
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in [self.trackingAreas copy]) [self removeTrackingArea:area];
    NSTrackingAreaOptions options = NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect;
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self userInfo:nil]];
}
- (void)viewDidMoveToWindow { [g_told addObject:self.window ? @"in" : @"out"]; }
- (void)mouseEntered:(NSEvent *)event { (void)event; [g_told addObject:@"enter"]; }
- (void)mouseExited:(NSEvent *)event { (void)event; [g_told addObject:@"exit"]; }
- (void)mouseDown:(NSEvent *)event { (void)event; [g_told addObject:@"down"]; }
- (void)mouseDragged:(NSEvent *)event { (void)event; [g_told addObject:@"drag"]; }
- (void)mouseUp:(NSEvent *)event {
    (void)event;
    [g_told addObject:@"up"];
    if (closes) [self.enclosingMenuItem.menu cancelTracking];
}
@end

/* It works as in any menu: it gets the pointer, a press and what follows it, is highlighted, and may close the menus */
static void test_result_with_the_view_of_an_item(void) {
    Program p = make_program(100, 40);
    CRResultTestView *view = [[CRResultTestView alloc] initWithFrame:NSMakeRect(0, 0, 60, 24)];
    view.autoresizingMask = NSViewWidthSizable;
    NSMenuItem *item = add(p.edit, @"Tags", p.target);
    item.view = view;
    pump();
    _CRModernMenuBarView *bar = menu_of(p).bar;
    click_at(bar, middle(bar.barLayout.items[2].frame));
    type(p, "quick");
    [g_told removeAllObjects];
    down(p);
    ASSERT_TRUE(logged(@[ @"update Edit", @"open Edit", @"in" ]));
    _CRModernMenuView *edit = shown(p)[0];
    ASSERT_TRUE(NSEqualRects([view convertRect:view.bounds toView:edit], [edit rectOfRow:4]));
    ASSERT_TRUE(!item.highlighted);
    point_at(view, NSMakePoint(20, 10));
    ASSERT_TRUE(item.highlighted);
    ASSERT_TRUE(logged(@[ @"enter" ]));
    point_at_row(edit, 0);
    ASSERT_TRUE(!item.highlighted);
    ASSERT_TRUE(logged(@[ @"exit" ]));

    /* the press is its own until the release, also over other rows and beside the menus */
    point_at(view, NSMakePoint(20, 10));
    user_act(view, NSMakePoint(20, 10), DOWN, 1);
    user_act(view, NSMakePoint(20, -20), MOVE, 1);
    user_act(view, NSMakePoint(20, 300), MOVE, 1);
    user_act(view, NSMakePoint(20, -20), UP, 1);
    pump();
    ASSERT_TRUE(logged(@[ @"enter", @"down", @"exit", @"drag", @"drag", @"up" ]));
    ASSERT_EQ((int)shown(p).count, 1);
    ASSERT_STR_EQ(text_of(p).UTF8String, "quick");

    point_at_row(edit, 0);
    [g_told removeAllObjects];
    view->closes = YES;
    click_at(view, NSMakePoint(20, 10));
    pump();
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    ASSERT_TRUE(logged(@[ @"enter", @"down", @"up", @"exit", @"out", @"close Edit" ]));
    ASSERT_TRUE(view.window == nil && view.superview == nil);
    end_program(p);
}

/* What is not a menu is not there for the pointer, and without transparency for the eye */
#ifdef _WIN32
/* Points of the window */
static BOOL has_pointer(HWND hwnd, CGFloat x, CGFloat y) {
    POINT at = { (LONG)x, (LONG)y };
    ClientToScreen(hwnd, &at);
    return SendMessageW(hwnd, WM_NCHITTEST, 0, MAKELPARAM(at.x, at.y)) == HTCLIENT;
}

static void test_result_only_the_menus_are_there(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        g_opaque = !transparent;
        Program p = search("zeb");
        g_opaque = NO;
        down(p);
        NSWindow *window = shown(p)[0].window;
        ASSERT_TRUE(window != nil && window == marker(p).window);
        HWND hwnd = _cr_win32_window_hwnd(window);
        ASSERT_TRUE(IsWindowVisible(hwnd) && GetActiveWindow() == _cr_win32_window_hwnd(p.window));
        NSRect menu = NSOffsetRect(shown(p)[0].menuRect, shown(p)[0].frame.origin.x, shown(p)[0].frame.origin.y);
        NSRect arrow = marker(p).frame;
        CGFloat low = window.contentView.frame.size.height - 2;
        ASSERT_TRUE(has_pointer(hwnd, NSMidX(menu), NSMinY(menu) + 3));
        ASSERT_TRUE(!has_pointer(hwnd, NSMaxX(arrow) - 2, NSMidY(arrow)));
        ASSERT_TRUE(!has_pointer(hwnd, 1, low));
        HRGN region = CreateRectRgn(0, 0, 0, 0);
        int kind = GetWindowRgn(hwnd, region);
        if (transparent) {
            ASSERT_EQ(kind, ERROR);
        } else {
            ASSERT_TRUE(PtInRegion(region, (int)NSMidX(menu), (int)NSMinY(menu) + 3));
            ASSERT_TRUE(PtInRegion(region, (int)NSMidX(arrow), (int)NSMidY(arrow)));
            ASSERT_TRUE(!PtInRegion(region, (int)NSMaxX(arrow) - 2, (int)NSMidY(arrow))); /* (between its lines) */
            ASSERT_TRUE(!PtInRegion(region, 1, (int)low));
        }
        DeleteObject(region);
        /* the parts are in points: on a monitor with another scale they are elsewhere */
        _CRPopupSession *session = [_CRPopupSession currentSession];
        _cr_win32_popup_set_scale(_cr_win32_window_peer(window), 1.5);
        session.pieces = session.pieces;
        ASSERT_TRUE(has_pointer(hwnd, NSMaxX(menu) * 1.5 - 3, NSMaxY(menu) * 1.5 - 3));
        ASSERT_TRUE(!has_pointer(hwnd, NSMidX(menu) * 1.5, NSMinY(menu) * 1.5 - 2));
        _cr_win32_popup_set_scale(_cr_win32_window_peer(window), 1.0);
        session.pieces = session.pieces;
        /* a press beside the menus closes everything */
        click_at(window.contentView, NSMakePoint(2, low));
        pump();
        ASSERT_TRUE([_CRPopupSession currentSession] == nil);
        end_program(p);
    }
}
#else
static void test_result_only_the_menus_are_there(void) {
    Program p = search("zeb");
    down(p);
    NSWindow *window = shown(p)[0].window;
    ASSERT_TRUE(window != nil && window == marker(p).window);
    GtkWidget *w = [(_CRPopupWindow *)window _gtkWindowWidget];
    if (![_CRPopupSession canBeTransparentInWindow:p.window]) {
        cairo_region_t *region = gdk_window_get_clip_region(gtk_widget_get_window(w));
        NSRect menu = shown(p)[0].frame, arrow = marker(p).frame;
        ASSERT_TRUE(cairo_region_contains_point(region, (int)NSMidX(menu), (int)NSMinY(menu) + 3));
        ASSERT_TRUE(cairo_region_contains_point(region, (int)NSMidX(arrow), (int)NSMidY(arrow)));
        ASSERT_TRUE(!cairo_region_contains_point(region, (int)NSMaxX(arrow) - 2, (int)NSMidY(arrow))); /* (between its lines) */
        ASSERT_TRUE(!cairo_region_contains_point(region, 1, (int)window.contentView.frame.size.height - 2));
        cairo_region_destroy(region);
    }
    /* a press beside the menus closes everything */
    NSView *content = window.contentView;
    click_at(content, NSMakePoint(2, content.frame.size.height - 3));
    pump();
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    end_program(p);
}
#endif

static void test_result_follows_the_appearance(void) {
    Program p = search("zeb");
    down(p);
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    BOOL dark = shown(p)[0].dark && shown(p)[3].dark;
    NSApp.appearance = nil;
    ASSERT_TRUE(dark && !shown(p)[0].dark && !shown(p)[3].dark);
    end_program(p);
}

#endif /* HAS_POPUPS */

void run_modern_result_tests(void) {
#ifdef HAS_POPUPS
    RUN_TEST(test_result_three_menus_deep);
    RUN_TEST(test_result_return_performs_it);
    RUN_TEST(test_result_which_is_disabled);
    RUN_TEST(test_result_which_opens_a_submenu);
    RUN_TEST(test_result_in_a_menu_longer_than_the_screen);
    RUN_TEST(test_result_beside_the_results_and_above_the_bar);
    RUN_TEST(test_result_in_a_menu_wider_than_the_room);
    RUN_TEST(test_result_in_the_same_menu);
    RUN_TEST(test_result_in_another_menu);
    RUN_TEST(test_result_typing_closes);
    RUN_TEST(test_result_escape_twice);
    RUN_TEST(test_result_the_program_changes_the_menus);
    RUN_TEST(test_result_in_menus_filled_when_they_open);
    RUN_TEST(test_result_under_the_pointer);
    RUN_TEST(test_result_with_a_submenu_under_the_pointer);
    RUN_TEST(test_result_pointer_goes_into_the_menus);
    RUN_TEST(test_result_click_in_the_menus);
    RUN_TEST(test_result_release_on_another_row);
    RUN_TEST(test_result_right_button_and_release_outside);
    RUN_TEST(test_result_selecting_text_performs_nothing);
    RUN_TEST(test_result_with_the_view_of_an_item);
    RUN_TEST(test_result_only_the_menus_are_there);
    RUN_TEST(test_result_follows_the_appearance);
#endif
}
