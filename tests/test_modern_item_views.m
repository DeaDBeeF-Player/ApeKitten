/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The views of menu items (NSMenuItem.view) in the menus which ApeKitten draws, in a context menu, its submenu and a menu of
 * the bar: where the view is, which events of the mouse and of the keyboard it gets, how it closes the menu, and that it is
 * the program's again after that. The events are those of GTK, the clock is the test's. Suite "modernitemviews"
 * (--suite=modernitemviews). In the menus of GTK: that the title is shown and nothing of this happens.
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "test_harness.h"
#include "render_view.h"
#include <unistd.h>
#import "../ApeKitten/AppKit/_CRAppKitInternal.h"
#import "../ApeKitten/AppKit/_CRMenus.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuController.h"

static void test_item_views_without_an_open_menu(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"M"];
    NSMenuItem *item = [menu addItemWithTitle:@"Tags" action:NULL keyEquivalent:@""];
    item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    ASSERT_TRUE(item.view.enclosingMenuItem == item);
    ASSERT_TRUE(!item.highlighted);
    [menu cancelTracking];
    [menu cancelTrackingWithoutAnimation];
    ASSERT_STR_EQ(item.title.UTF8String, "Tags");
    ASSERT_TRUE(item.view.window == nil);
}

#if CR_GTK == 3

static void pump(void) { cr_test_pump_steps_until_quiet(20, 1000); }

/* --- The program --- */

static NSMutableArray<NSString *> *g_told;

/* Tells what it gets: "enter", "move 10,5", "down", "drag 10,5", "up 10,5", "exit", "key a" */
@interface CRItemTestView : NSView {
@public
    BOOL takesKeys, closes;
    int drawn;
    BOOL drawnHighlighted;
}
@end
@implementation CRItemTestView
- (BOOL)acceptsFirstResponder { return takesKeys; }
- (void)viewDidMoveToWindow {
    [g_told addObject:self.window ? @"in" : @"out"];
    if (self.window && takesKeys) [self.window makeFirstResponder:self];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in [self.trackingAreas copy]) [self removeTrackingArea:area];
    NSTrackingAreaOptions options = NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways |
                                    NSTrackingInVisibleRect;
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self userInfo:nil]];
}
- (void)tell:(NSString *)what of:(NSEvent *)event {
    NSPoint at = [self convertPoint:event.locationInWindow fromView:nil];
    [g_told addObject:[NSString stringWithFormat:@"%@ %d,%d", what, (int)at.x, (int)at.y]];
}
- (void)mouseEntered:(NSEvent *)event { (void)event; [g_told addObject:@"enter"]; }
- (void)mouseExited:(NSEvent *)event { (void)event; [g_told addObject:@"exit"]; }
- (void)mouseMoved:(NSEvent *)event { [self tell:@"move" of:event]; }
- (void)mouseDown:(NSEvent *)event { [self tell:@"down" of:event]; }
- (void)mouseDragged:(NSEvent *)event { [self tell:@"drag" of:event]; }
- (void)rightMouseDragged:(NSEvent *)event { [self tell:@"drag" of:event]; }
- (void)rightMouseUp:(NSEvent *)event { [self tell:@"right up" of:event]; }
- (void)mouseUp:(NSEvent *)event {
    [self tell:@"up" of:event];
    if (closes) [self.enclosingMenuItem.menu cancelTracking];
}
- (void)keyDown:(NSEvent *)event {
    if ([event.characters isEqualToString:@"a"]) [g_told addObject:@"key a"];
    else [super keyDown:event];
}
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    drawn++;
    drawnHighlighted = self.enclosingMenuItem.highlighted;
}
@end

@interface CRItemTestTarget : NSObject <NSMenuDelegate>
@end
@implementation CRItemTestTarget
- (void)act:(NSMenuItem *)sender { [g_told addObject:[@"do " stringByAppendingString:sender.title]]; }
- (void)menuWillOpen:(NSMenu *)menu { [g_told addObject:[@"open " stringByAppendingString:menu.title]]; }
- (void)menuDidClose:(NSMenu *)menu { [g_told addObject:[@"close " stringByAppendingString:menu.title]]; }
@end

typedef struct {
    NSWindow *window;
    NSView *area;
    CRItemTestView *view, *inner; /* of the item in the menu, and of the one in its submenu */
    CRItemTestTarget *target;
} Program;

static NSTimeInterval test_clock(void) { return 100.0; }

static CRItemTestView *make_view(void) {
    CRItemTestView *view = [[CRItemTestView alloc] initWithFrame:NSMakeRect(0, 0, 60, 24)];
    view.autoresizingMask = NSViewWidthSizable;
    return view;
}

/* 0 One, 1 Tags (the view), 2 Two, 3 More > (0 Deep, 1 Inner (a view)) */
static NSMenu *make_menu(Program *p) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Menu"];
    menu.delegate = p->target;
    [menu addItemWithTitle:@"One" action:@selector(act:) keyEquivalent:@""].target = p->target;
    NSMenuItem *item = [menu addItemWithTitle:@"Tags" action:@selector(act:) keyEquivalent:@""];
    item.target = p->target;
    item.view = p->view = make_view();
    [menu addItemWithTitle:@"Two" action:@selector(act:) keyEquivalent:@""].target = p->target;
    NSMenu *more = [[NSMenu alloc] initWithTitle:@"More"];
    more.delegate = p->target;
    [more addItemWithTitle:@"Deep" action:@selector(act:) keyEquivalent:@""].target = p->target;
    item = [more addItemWithTitle:@"Inner" action:@selector(act:) keyEquivalent:@""];
    item.target = p->target;
    item.view = p->inner = make_view();
    [menu addItemWithTitle:@"More" action:NULL keyEquivalent:@""].submenu = more;
    return menu;
}

static Program make_program(BOOL modern, BOOL bar) {
    render_prepare_colours();
    g_told = [NSMutableArray array];
    _CRModernMenuResetForTests(modern ? -1 : 0);
    CRSetModernMenusEnabled(YES);
    _CRModernMenuClock = test_clock;
    Program p;
    p.target = [[CRItemTestTarget alloc] init];
    NSMenu *menu = make_menu(&p);
    if (bar) {
        NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
        [main addItemWithTitle:@"Menu" action:NULL keyEquivalent:@""].submenu = menu;
        NSApp.mainMenu = main;
    }
    p.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 300)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    p.window.releasedWhenClosed = NO;
    p.area = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
    if (!bar) p.area.menu = menu;
    [p.window.contentView addSubview:p.area];
    render_make_key(p.window);
    pump();
    [g_told removeAllObjects];
    return p;
}

static void end_program(Program p) {
    [p.window close];
    NSApp.mainMenu = nil;
    pump();
    _CRModernMenuClock = NULL;
    _CRModernMenuResetForTests(-1);
}

static NSString *told(void) {
    NSString *all = [g_told componentsJoinedByString:@", "];
    [g_told removeAllObjects];
    return all;
}

#define TOLD(text, expected) ASSERT_STR_EQ((text ?: @"(nothing)").UTF8String, expected)

/* --- The user (as in test_modern_context.m) --- */

static int open_menus(void) { return (int)[_CRPopupSession currentSession].popups.count; }

static _CRModernMenuView *menu_view(int level) {
    NSArray<_CRPopupWindow *> *popups = [_CRPopupSession currentSession].popups;
    return level < (int)popups.count ? (_CRModernMenuView *)popups[(NSUInteger)level].contentView : nil;
}

typedef enum { MOVE, DOWN, UP } Act;

static void act_at(NSView *view, NSPoint at, Act act, guint button) {
    GtkWidget *w = [view _gtkWidget];
    if (act == MOVE) _cr_gtk_test_motion(w, at.x, at.y, button == 3 ? GDK_BUTTON3_MASK : button ? GDK_BUTTON1_MASK : 0);
    else if (act == DOWN) _cr_gtk_test_press(w, at.x, at.y, button, 1, 0);
    else _cr_gtk_test_release(w, at.x, at.y, button, 0);
}

/* (x, 12) of a row */
static void on_row(int level, int row, double x, Act act, guint button) {
    _CRModernMenuView *view = menu_view(level);
    if (!view) return;
    NSRect r = [view rectOfRow:row];
    act_at(view, NSMakePoint(NSMinX(r) + x, NSMinY(r) + 12), act, button);
}

static void key(NSWindow *window, guint keyval) { _cr_gtk_test_window_key([window _gtkWindowWidget], keyval, 0, 0); }

static gboolean later_cb(gpointer data) {
    void (^block)(void) = (__bridge_transfer void (^)(void))data;
    block();
    return G_SOURCE_REMOVE;
}

/* Opens the context menu; the user acts from its loop. What is open after that is closed, so that nothing hangs. */
static void with_context_menu(Program p, void (^acts)(void)) {
    void (^block)(void) = ^{
        acts();
        [[_CRPopupSession currentSession] end];
    };
    g_idle_add_full(G_PRIORITY_DEFAULT, later_cb, (__bridge_retained void *)[block copy], NULL);
    act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
}

static void release_opening(Program p) { act_at(p.area, NSMakePoint(60, 30), UP, 3); }

/* --- The tests --- */

static void test_item_view_place_and_life(void) {
    Program p = make_program(YES, NO);
    for (int time = 0; time < 2; time++) { /* it works at the next opening too */
        __block NSString *opened = nil;
        __block BOOL there = NO, enclosed = NO;
        __block double width = 0, height = 0, row = 0;
        with_context_menu(p, ^{
            release_opening(p);
            opened = told();
            NSRect r = [menu_view(0) rectOfRow:1];
            there = NSEqualRects([p.view convertRect:p.view.bounds toView:menu_view(0)], r);
            enclosed = p.view.window == menu_view(0).window && p.view.enclosingMenuItem.menu == p.area.menu;
            width = p.view.frame.size.width;
            height = p.view.frame.size.height;
            row = r.size.width;
            key(p.window, GDK_KEY_Escape);
        });
        TOLD(opened, "open Menu, in");
        ASSERT_TRUE(there && enclosed);
        ASSERT_DOUBLE_EQ(width, row, 0);
        ASSERT_DOUBLE_EQ(height, 24, 0);
        TOLD(told(), "out, close Menu");
        ASSERT_TRUE(p.view.window == nil && p.view.superview == nil);
        ASSERT_TRUE(p.view.enclosingMenuItem != nil);
    }
    end_program(p);
}

static void test_item_view_gets_the_mouse(void) {
    Program p = make_program(YES, NO);
    __block NSString *moved = nil, *clicked = nil, *away = nil, *left = nil;
    __block BOOL lit = NO, unlit = YES;
    __block int open = 0;
    with_context_menu(p, ^{
        release_opening(p);
        on_row(0, 0, 20, MOVE, 0);
        told();
        on_row(0, 1, 20, MOVE, 0);
        on_row(0, 1, 30, MOVE, 0);
        lit = p.view.enclosingMenuItem.highlighted;
        moved = told();
        on_row(0, 1, 30, DOWN, 1);
        on_row(0, 1, 30, UP, 1);
        open = open_menus();
        clicked = told();
        /* a press of the view is the view's, wherever the pointer goes */
        on_row(0, 1, 30, DOWN, 1);
        on_row(0, 0, 30, MOVE, 1);
        on_row(0, 0, 30, UP, 1);
        away = told();
        on_row(0, 1, 30, MOVE, 0);
        told();
        on_row(0, 2, 30, MOVE, 0);
        left = told();
        unlit = p.view.enclosingMenuItem.highlighted;
    });
    TOLD(moved, "enter, move 20,12, move 30,12");
    ASSERT_TRUE(lit && !unlit);
    TOLD(clicked, "down 30,12, up 30,12");
    ASSERT_EQ(open, 1);
    TOLD(away, "down 30,12, exit, drag 30,38, up 30,38"); /* (the view is not flipped) */
    TOLD(left, "exit");
    end_program(p);
}

/* A press on another row, and the one which opened the menu, are released on the view */
static void test_item_view_gets_a_drag_from_elsewhere(void) {
    Program p = make_program(YES, NO);
    __block NSString *dragged = nil, *opening = nil;
    __block int open = 0;
    with_context_menu(p, ^{
        release_opening(p);
        on_row(0, 0, 20, MOVE, 0);
        on_row(0, 0, 20, DOWN, 1);
        told();
        on_row(0, 1, 20, MOVE, 1);
        on_row(0, 1, 40, MOVE, 1);
        on_row(0, 1, 40, UP, 1);
        dragged = told();
        open = open_menus();
    });
    /* (an area without NSTrackingEnabledDuringMouseDrag does not hear that the pointer came with a button down) */
    TOLD(dragged, "drag 20,12, drag 40,12, up 40,12");
    ASSERT_EQ(open, 1);
    told();
    with_context_menu(p, ^{
        on_row(0, 0, 20, MOVE, 3);
        told();
        on_row(0, 1, 20, MOVE, 3);
        on_row(0, 1, 20, UP, 3);
        opening = told();
        open = open_menus();
    });
    TOLD(opening, "drag 20,12, exit, right up 20,12"); /* (the view which was pressed gets its release in between) */
    ASSERT_EQ(open, 1);
    end_program(p);
}

static void test_item_view_closes_the_menu(void) {
    Program p = make_program(YES, NO);
    p.view->closes = p.inner->closes = YES;
    __block NSString *all = nil;
    __block int open = -1;
    with_context_menu(p, ^{
        release_opening(p);
        on_row(0, 0, 20, MOVE, 0);
        on_row(0, 1, 20, MOVE, 0);
        on_row(0, 1, 20, DOWN, 1);
        told();
        on_row(0, 1, 20, UP, 1);
        open = open_menus();
        all = told();
    });
    ASSERT_EQ(open, 0);
    TOLD(all, "up 20,12, exit, out");
    TOLD(told(), "close Menu");
    /* that of a submenu closes all of them */
    open = -1;
    with_context_menu(p, ^{
        release_opening(p);
        on_row(0, 0, 20, MOVE, 0);
        on_row(0, 3, 20, MOVE, 0);
        on_row(0, 3, 20, DOWN, 1);
        on_row(0, 3, 20, UP, 1);
        if (open_menus() != 2) return;
        on_row(1, 0, 20, MOVE, 0);
        on_row(1, 1, 20, MOVE, 0);
        on_row(1, 1, 20, DOWN, 1);
        told();
        on_row(1, 1, 20, UP, 1);
        open = open_menus();
        all = told();
    });
    ASSERT_EQ(open, 0);
    TOLD(all, "up 20,12, exit, out, close More, out");
    TOLD(told(), "close Menu");
    ASSERT_TRUE(p.inner.window == nil && p.view.window == nil);
    end_program(p);
}

static void test_item_view_gets_the_keys(void) {
    Program p = make_program(YES, NO);
    p.view->takesKeys = YES;
    __block NSString *typed = nil;
    __block int focused = -2, open = -1;
    with_context_menu(p, ^{
        release_opening(p);
        told();
        key(p.window, GDK_KEY_a);
        typed = told();
        /* what it does not take is the menu's */
        key(p.window, GDK_KEY_Down);
        focused = (int)menu_view(0).focusedRow;
        key(p.window, GDK_KEY_Escape);
        open = open_menus();
    });
    TOLD(typed, "key a");
    ASSERT_TRUE(focused >= 0);
    ASSERT_EQ(open, 0);
    end_program(p);
}

static void test_item_view_is_drawn_with_the_highlight(void) {
    Program p = make_program(YES, NO);
    __block BOOL before = YES, on = NO, after = YES;
    with_context_menu(p, ^{
        release_opening(p);
        on_row(0, 0, 20, MOVE, 0);
        cr_test_pump_steps(40, 1000);
        before = p.view->drawnHighlighted;
        on_row(0, 1, 20, MOVE, 0);
        cr_test_pump_steps(40, 1000);
        on = p.view->drawnHighlighted;
        on_row(0, 2, 20, MOVE, 0);
        cr_test_pump_steps(40, 1000);
        after = p.view->drawnHighlighted;
    });
    ASSERT_TRUE(p.view->drawn > 0);
    ASSERT_TRUE(!before && on && !after);
    end_program(p);
}

static void test_item_view_in_a_menu_of_the_bar(void) {
    Program p = make_program(YES, YES);
    p.view->closes = YES;
    _CRModernMenuController *controller = [p.window _modernMenu];
    for (int time = 0; time < 2; time++) {
        NSRect title = controller.bar.barLayout.items[0].frame;
        act_at(controller.bar, NSMakePoint(NSMidX(title), NSMidY(title)), DOWN, 1);
        act_at(controller.bar, NSMakePoint(NSMidX(title), NSMidY(title)), UP, 1);
        pump();
        ASSERT_EQ(open_menus(), 1);
        ASSERT_TRUE(p.view.window == menu_view(0).window);
        on_row(0, 0, 20, MOVE, 0);
        on_row(0, 1, 20, MOVE, 0);
        on_row(0, 1, 20, DOWN, 1);
        told();
        on_row(0, 1, 20, UP, 1);
        ASSERT_EQ(open_menus(), 0);
        ASSERT_TRUE([told() hasPrefix:@"up 20,12"]);
        ASSERT_TRUE(p.view.window == nil);
        pump();
        told();
    }
    end_program(p);
}

/* In the Help menu what is typed is for the search field, also after its text was deleted and the view came back */
static void test_item_view_beside_the_search_field(void) {
    Program p = make_program(YES, YES);
    p.view->takesKeys = YES;
    NSApp.helpMenu = p.view.enclosingMenuItem.menu;
    _CRModernMenuController *controller = [p.window _modernMenu];
    NSRect title = controller.bar.barLayout.items[0].frame;
    act_at(controller.bar, NSMakePoint(NSMidX(title), NSMidY(title)), DOWN, 1);
    act_at(controller.bar, NSMakePoint(NSMidX(title), NSMidY(title)), UP, 1);
    pump();
    NSTextField *field = controller.search.bar.field;
    ASSERT_TRUE(field != nil && p.view.window == field.window);
    key(p.window, GDK_KEY_o);
    pump();
    ASSERT_STR_EQ(field.stringValue.UTF8String, "o");
    ASSERT_TRUE(p.view.window == nil); /* (the results are shown) */
    key(p.window, GDK_KEY_BackSpace);
    pump();
    ASSERT_STR_EQ(field.stringValue.UTF8String, "");
    ASSERT_TRUE(p.view.window == field.window);
    key(p.window, GDK_KEY_a);
    pump();
    ASSERT_STR_EQ(field.stringValue.UTF8String, "a");
    key(p.window, GDK_KEY_Escape);
    key(p.window, GDK_KEY_Escape);
    ASSERT_EQ(open_menus(), 0);
    ASSERT_TRUE(p.view.window == nil);
    NSApp.helpMenu = nil;
    end_program(p);
}

/* An alternate item with a view: the view is in the menu while Alt is held, and the one of the next row stays there */
static void test_item_view_of_an_alternate(void) {
    Program p = make_program(YES, NO);
    CRItemTestView *other = make_view();
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Other" action:@selector(act:) keyEquivalent:@""];
    item.target = p.target;
    item.view = other;
    item.keyEquivalentModifierMask = NSEventModifierFlagOption;
    item.alternate = YES;
    [p.area.menu insertItem:item atIndex:1];
    __block BOOL before = YES, during = NO, after = YES, lit = NO, unlit = YES, stays = YES;
    __block NSRect row = NSZeroRect, place = NSZeroRect;
    __block NSString *moved = nil;
    with_context_menu(p, ^{
        GtkWidget *window = [p.window _gtkWindowWidget];
        release_opening(p);
        on_row(0, 0, 20, MOVE, 0);
        before = other.window != nil;
        told();
        _cr_gtk_test_send_key(window, GDK_KEY_PRESS, GDK_KEY_Alt_L, 0);
        during = other.window && other.window == menu_view(0).window;
        lit = item.highlighted;
        row = [menu_view(0) rectOfRow:0];
        place = [other convertRect:other.bounds toView:menu_view(0)];
        stays = p.view.window == menu_view(0).window;
        told();
        _cr_gtk_test_motion([menu_view(0) _gtkWidget], NSMinX(row) + 30, NSMinY(row) + 12, GDK_MOD1_MASK);
        moved = told();
        _cr_gtk_test_send_key(window, GDK_KEY_RELEASE, GDK_KEY_Alt_L, GDK_MOD1_MASK);
        after = other.window != nil;
        unlit = item.highlighted;
        stays = stays && p.view.window == menu_view(0).window;
    });
    ASSERT_TRUE(!before && during && !after);
    ASSERT_TRUE(lit && !unlit && stays);
    ASSERT_DOUBLE_EQ(place.origin.x, row.origin.x, 0);
    ASSERT_DOUBLE_EQ(place.origin.y, row.origin.y, 0);
    ASSERT_DOUBLE_EQ(place.size.width, row.size.width, 0);
    ASSERT_TRUE([moved hasPrefix:@"enter"]);
    ASSERT_TRUE(other.window == nil && other.superview == nil && p.view.superview == nil);
    end_program(p);
}

/* The menu of GTK which is open, or NULL */
static GtkWidget *native_menu(void) {
    GtkWidget *found = NULL;
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l && !found; l = l->next) {
        GtkWidget *child = gtk_widget_get_mapped(l->data) ? gtk_bin_get_child(GTK_BIN(l->data)) : NULL;
        if (child && GTK_IS_MENU(child)) found = child;
    }
    _cr_gtk_toplevels_free(tops);
    return found;
}

/* The menus of GTK: the item with its title, which performs */
static void test_item_view_switched_off(void) {
    Program p = make_program(NO, NO);
    __block BOOL shown = NO, inMenu = YES, highlighted = YES;
    with_context_menu(p, ^{
        GtkWidget *menu = native_menu();
        GtkWidget *entry = menu ? _cr_gtk_test_menu_entry(menu, "Tags") : NULL;
        shown = entry != NULL;
        inMenu = p.view.window != nil || p.view.superview != nil;
        highlighted = p.view.enclosingMenuItem.highlighted;
        if (entry) gtk_menu_shell_activate_item(GTK_MENU_SHELL(menu), entry, TRUE);
        else if (menu) gtk_menu_shell_deactivate(GTK_MENU_SHELL(menu));
    });
    pump();
    ASSERT_TRUE(shown && !inMenu && !highlighted);
    ASSERT_TRUE([g_told containsObject:@"do Tags"]);
    end_program(p);
}

#endif /* CR_GTK == 3 */

void run_modern_item_views_tests(void) {
    RUN_TEST(test_item_views_without_an_open_menu);
#if CR_GTK == 3
    alarm(60); /* a menu which does not close would keep the program for ever */
    RUN_TEST(test_item_view_place_and_life);
    RUN_TEST(test_item_view_gets_the_mouse);
    RUN_TEST(test_item_view_gets_a_drag_from_elsewhere);
    RUN_TEST(test_item_view_closes_the_menu);
    RUN_TEST(test_item_view_gets_the_keys);
    RUN_TEST(test_item_view_is_drawn_with_the_highlight);
    RUN_TEST(test_item_view_in_a_menu_of_the_bar);
    RUN_TEST(test_item_view_beside_the_search_field);
    RUN_TEST(test_item_view_of_an_alternate);
    RUN_TEST(test_item_view_switched_off);
    alarm(0);
#endif
}
