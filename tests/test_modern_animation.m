/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The menus which ApeKitten draws fade in and out: the opacity at each time, input from the first picture on and none for a
 * menu which fades away, what is not animated. The clock is the test's (_CRAnimationStep). Suite
 * "modernanimation", on Windows "modern_animation"; without popup windows it has no tests.
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "test_harness.h"
#include "menu_events.h"
#import "../ApeKitten/AppKit/_CRAnimation.h"
#import "../ApeKitten/AppKit/_CRAppKitInternal.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuController.h"
#import "../ApeKitten/AppKit/_CRModernMenuMetrics.h"

#ifdef HAS_POPUPS

#ifndef _WIN32
#include "gtk_test_helpers.h"

/* An X11 display is composited when somebody owns this selection. Nothing is blended then, but all of the program behaves as
   if it were. */
static void set_composited(BOOL composited) {
    static GdkWindow *owner;
    GdkDisplay *display = gdk_display_get_default();
    GdkScreen *screen = gdk_display_get_default_screen(display);
    if (!g_str_has_prefix(G_OBJECT_TYPE_NAME(display), "GdkX11")) return;
    GdkAtom selection = gdk_atom_intern("_NET_WM_CM_S0", FALSE);
    if (composited && !gdk_screen_is_composited(screen)) {
        GdkWindowAttr attributes = { .window_type = GDK_WINDOW_TEMP, .wclass = GDK_INPUT_ONLY, .width = 1, .height = 1 };
        owner = gdk_window_new(gdk_screen_get_root_window(screen), &attributes, 0);
        gdk_selection_owner_set_for_display(display, owner, selection, GDK_CURRENT_TIME, FALSE);
    } else if (!composited && owner) {
        gdk_selection_owner_set_for_display(display, NULL, selection, GDK_CURRENT_TIME, FALSE);
        gdk_window_destroy(owner);
        owner = NULL;
    }
    gdk_display_sync(display);
    menu_pump();
}
#else
static void set_composited(BOOL composited) { (void)composited; }
#endif

@interface CRAnimationTestTarget : NSObject
@property (nonatomic) int actions;
@end
@implementation CRAnimationTestTarget
- (void)act:(id)sender { (void)sender; self.actions++; }
@end

typedef struct {
    NSWindow *window;
    NSMenu *file;
    CRAnimationTestTarget *target;
} Program;

static NSTimeInterval still_clock(void) { return 100.0; }

static NSMenu *add_menu(NSMenu *menu, NSString *title, NSArray<NSString *> *items, id target) {
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
    [menu addItemWithTitle:title action:NULL keyEquivalent:@""].submenu = submenu;
    for (NSString *name in items) [submenu addItemWithTitle:name action:@selector(act:) keyEquivalent:@""].target = target;
    return submenu;
}

/* File: New, Open, Close, More > (One, Two, Three);  Edit: Copy, Paste */
static Program make_program_at(NSPoint origin) {
    render_prepare_colours();
    _CRModernMenuResetForTests(-1);
    CRSetModernMenusEnabled(YES);
    _CRModernMenuClock = still_clock;
    _CRAnimationSetTestClock(YES);
    _CRAnimationsSetWanted(1);
    Program p;
    p.target = [[CRAnimationTestTarget alloc] init];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    p.file = add_menu(main, @"File", @[ @"New", @"Open", @"Close" ], p.target);
    add_menu(p.file, @"More", @[ @"One", @"Two", @"Three" ], p.target);
    add_menu(main, @"Edit", @[ @"Copy", @"Paste" ], p.target);
    NSApp.mainMenu = main;
    p.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(origin.x, origin.y, 400, 200)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    p.window.releasedWhenClosed = NO;
    render_make_key(p.window);
    menu_pump();
    return p;
}

static Program make_program(void) { return make_program_at(NSMakePoint(100, 100)); }

static void end_program(Program p) {
    [p.window close];
    NSApp.mainMenu = nil;
    _CRAnimationStep(0);
    _CRAnimationStep(1e6); /* (whatever still runs) */
    menu_pump();
    _CRAnimationsSetWanted(0);
    _CRAnimationSetTestClock(NO);
    _CRModernMenuClock = NULL;
    _CRModernMenuResetForTests(-1);
}

static _CRModernMenuController *menu_of(Program p) { return [p.window _modernMenu]; }
static int open_menus(Program p) { return (int)menu_of(p).menuViews.count; }

/* The view of an open menu, after it was drawn */
static _CRModernMenuView *view_of(Program p, int level) {
    menu_pump();
    return level < open_menus(p) ? menu_of(p).menuViews[(NSUInteger)level] : nil;
}

static NSPoint middle(NSRect r) { return NSMakePoint(floor(NSMidX(r)), floor(NSMidY(r))); }

static void click_bar(Program p, int item) {
    _CRModernMenuBarView *bar = menu_of(p).bar;
    NSPoint at = middle(bar.barLayout.items[(NSUInteger)item].frame);
    user_act(bar, at, DOWN, 1);
    user_act(bar, at, UP, 1);
}

static void move_on_bar(Program p, int item) {
    _CRModernMenuBarView *bar = menu_of(p).bar;
    user_act(bar, middle(bar.barLayout.items[(NSUInteger)item].frame), MOVE, 0);
}

static void click_row(_CRModernMenuView *view, int row) {
    user_act(view, middle([view rectOfRow:0]), MOVE, 0);
    NSPoint at = middle([view rectOfRow:row]);
    user_act(view, at, MOVE, 0);
    user_act(view, at, DOWN, 1);
    user_act(view, at, UP, 1);
}

static BOOL on_screen(NSWindow *popup) {
#ifdef _WIN32
    return IsWindowVisible(_cr_win32_window_hwnd(popup)) != 0;
#else
    return gtk_widget_get_mapped([popup _gtkWindowWidget]) != 0;
#endif
}

/* Whether a menu which is closed fades (X11 without a compositing manager: it doesn't) */
static BOOL fades(Program p) { return [_CRPopupSession canBeTransparentInWindow:p.window]; }

/* Too weak to be seen, but not 0 */
static BOOL unseen(NSWindow *popup) { return popup.alphaValue > 0 && popup.alphaValue < 0.02; }

static void test_menu_fades_in(void) {
    Program p = make_program();
    ASSERT_TRUE(fades(p)); /* (else the tests below look at less) */
    click_bar(p, 0);
    NSWindow *popup = view_of(p, 0).window;
    ASSERT_TRUE(on_screen(popup) && unseen(popup));
    /* the time begins with the first picture after it was drawn, however late that is */
    _CRAnimationStep(10);
    ASSERT_TRUE(unseen(popup));
    _CRAnimationStep(10.05);
    ASSERT_DOUBLE_EQ(popup.alphaValue, 0.5, 0.01);
    _CRAnimationStep(10.075);
    ASSERT_DOUBLE_EQ(popup.alphaValue, 0.75, 0.01);
    _CRAnimationStep(10.1001);
    ASSERT_TRUE(popup.alphaValue == 1);
    ASSERT_TRUE(!_CRAnimationIsRunning(popup, @"alphaValue"));
    end_program(p);
}

static void test_submenu_fades_in(void) {
    Program p = make_program();
    click_bar(p, 0);
    _CRModernMenuView *first = view_of(p, 0);
    _CRAnimationStep(0);
    _CRAnimationStep(0.05);
    click_row(first, 3);
    _CRModernMenuView *second = view_of(p, 1);
    ASSERT_TRUE(second != nil);
    ASSERT_TRUE(unseen(second.window));
    /* beside its row */
    int ax, ay, bx, by;
    window_origin(first.window, &ax, &ay);
    window_origin(second.window, &bx, &by);
    ASSERT_EQ(by + (int)[second rectOfRow:0].origin.y, ay + (int)[first rectOfRow:3].origin.y);
    /* both have their own time */
    _CRAnimationStep(0.2);
    _CRAnimationStep(0.25);
    ASSERT_TRUE(first.window.alphaValue == 1);
    ASSERT_DOUBLE_EQ(second.window.alphaValue, 0.5, 0.01);
    end_program(p);
}

/* It fades out from where it is */
static void test_menu_closes_while_it_fades_in(void) {
    Program p = make_program();
    click_bar(p, 0);
    _CRModernMenuView *view = view_of(p, 0);
    NSWindow *popup = view.window;
    _CRAnimationStep(0);
    _CRAnimationStep(0.05);
    click_row(view, 2);
    ASSERT_EQ(p.target.actions, 1);
    ASSERT_DOUBLE_EQ(popup.alphaValue, 0.5, 0.01);
    _CRAnimationStep(1);
    _CRAnimationStep(1.05);
    ASSERT_DOUBLE_EQ(popup.alphaValue, 0.25, 0.01);
    ASSERT_TRUE(on_screen(popup));
    _CRAnimationStep(1.1001);
    ASSERT_TRUE(!on_screen(popup));
    end_program(p);
}

/* The first picture is there, and nobody sees it yet */
static void test_menu_has_input_from_the_first_picture(void) {
    Program p = make_program();
    click_bar(p, 0);
    _CRModernMenuView *view = view_of(p, 0);
    NSWindow *popup = view.window;
    ASSERT_TRUE(fades(p) ? unseen(popup) : popup.alphaValue == 1);
    click_row(view, 2);
    /* the action doesn't wait, nor does the end of the session */
    ASSERT_EQ(p.target.actions, 1);
    ASSERT_EQ(open_menus(p), 0);
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    ASSERT_TRUE(on_screen(popup) == fades(p));
    _CRAnimationStep(5);
    _CRAnimationStep(5.1001);
    ASSERT_TRUE(!on_screen(popup));
    end_program(p);
}

/* As the display of the tests is, which mostly is not composited: a menu is there at once, and closed at once */
static void test_menu_not_composited(void) {
    Program p = make_program();
    click_bar(p, 0);
    _CRModernMenuView *view = view_of(p, 0);
    NSWindow *popup = view.window;
    ASSERT_TRUE(fades(p) ? unseen(popup) : popup.alphaValue == 1);
    click_row(view, 1);
    ASSERT_EQ(p.target.actions, 1);
    ASSERT_TRUE(on_screen(popup) == fades(p));
    end_program(p);
}

static void test_menu_changes_to_the_next(void) {
    Program p = make_program();
    click_bar(p, 0);
    _CRModernMenuView *old = view_of(p, 0);
    NSWindow *popup = old.window;
    _CRAnimationStep(0);
    _CRAnimationStep(1);
    move_on_bar(p, 1);
    _CRModernMenuView *view = view_of(p, 0);
    ASSERT_TRUE(view != nil && view != old);
    if (fades(p)) {
        ASSERT_TRUE(popup.alphaValue == 1 && unseen(view.window));
        _CRAnimationStep(2);
        _CRAnimationStep(2.05);
        ASSERT_DOUBLE_EQ(popup.alphaValue, 0.5, 0.01);
        ASSERT_DOUBLE_EQ(view.window.alphaValue, 0.5, 0.01);
        ASSERT_TRUE(on_screen(popup) && on_screen(view.window));
        /* a press on the old one, left of the new one, is none in a menu */
        user_act(old, NSMakePoint(old.menuRect.origin.x + 4, middle([old rectOfRow:3]).y), DOWN, 1);
        ASSERT_EQ(open_menus(p), 0);
        ASSERT_EQ(p.target.actions, 0);
    }
    end_program(p);
}

/* The next session begins while the menu of the last one is still to be seen */
static void test_menu_opens_while_another_fades(void) {
    Program p = make_program();
    click_bar(p, 0);
    NSWindow *popup = view_of(p, 0).window;
    user_key(p.window, UserKeyEscape, 0);
    user_key(p.window, UserKeyEscape, 0);
    ASSERT_TRUE([_CRPopupSession currentSession] == nil);
    _CRAnimationStep(0);
    _CRAnimationStep(0.04);
    menu_pump();
    ASSERT_TRUE(on_screen(popup) == fades(p));
    click_bar(p, 0);
    _CRModernMenuView *view = view_of(p, 0);
    ASSERT_TRUE(view != nil && view.window != popup);
    ASSERT_TRUE(on_screen(popup) == fades(p));
    /* its end is none of the new session */
    _CRAnimationStep(0.11);
    ASSERT_TRUE(!on_screen(popup));
    ASSERT_EQ(open_menus(p), 1);
    click_row(view, 0);
    ASSERT_EQ(p.target.actions, 1);
    end_program(p);
}

/* An item opens a window, or brings one to the front. On Wayland a menu which only fades has the grab, and the window would
   get no keys: it goes at once there. */
static void test_menu_fades_not_over_a_new_window(void) {
    Program p = make_program();
    BOOL stays = fades(p);
#ifndef _WIN32
    if (strcmp(G_OBJECT_TYPE_NAME(gdk_display_get_default()), "GdkWaylandDisplay") == 0) stays = NO;
#endif
    NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 300, 200, 100)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    other.releasedWhenClosed = NO;
    BOOL still[2];
    for (int i = 0; i < 2; i++) { /* a new window, one which is there */
        click_bar(p, 0);
        NSWindow *popup = view_of(p, 0).window;
        click_row(view_of(p, 0), 0);
        [other makeKeyAndOrderFront:nil];
        still[i] = on_screen(popup);
        menu_pump();
        _CRAnimationStep(1000 + i);
        _CRAnimationStep(1000.5 + i);
        [p.window makeKeyAndOrderFront:nil];
        menu_pump();
    }
    [other close];
    end_program(p);
    ASSERT_EQ(still[0], stays);
    ASSERT_EQ(still[1], stays);
}

/* The window goes: what fades over it goes too */
static void test_menu_fades_not_without_its_window(void) {
    Program p = make_program();
    click_bar(p, 0);
    NSWindow *popup = view_of(p, 0).window;
    click_row(view_of(p, 0), 0);
    ASSERT_TRUE(on_screen(popup) == fades(p));
    [p.window orderOut:nil];
    menu_pump();
    ASSERT_TRUE(!on_screen(popup));
    end_program(p);
    /* and with a menu open */
    p = make_program();
    click_bar(p, 0);
    popup = view_of(p, 0).window;
    [p.window close];
    ASSERT_TRUE(!on_screen(popup));
    end_program(p);
}

static void test_menu_changed_while_it_opens(void) {
    Program p = make_program();
    click_bar(p, 0);
    _CRModernMenuView *view = view_of(p, 0);
    _CRAnimationStep(0);
    _CRAnimationStep(0.02);
    CGFloat before = view.menuRect.size.height;
    [p.file addItemWithTitle:@"Late" action:@selector(act:) keyEquivalent:@""].target = p.target;
    menu_pump();
    ASSERT_TRUE(view_of(p, 0) == view && view.menuRect.size.height > before);
    /* the animation goes on */
    _CRAnimationStep(0.05);
    ASSERT_DOUBLE_EQ(view.window.alphaValue, 0.5, 0.01);
    _CRAnimationStep(0.11);
    ASSERT_TRUE(view.window.alphaValue == 1);
    end_program(p);
}

static void test_menu_without_transparency(void) {
    Program p = make_program();
    CRSetModernMenuTransparencyEnabled(NO);
    click_bar(p, 0);
    _CRModernMenuView *view = view_of(p, 0);
    NSWindow *popup = view.window;
    ASSERT_TRUE(popup.alphaValue == 1);
    click_row(view, 0);
    ASSERT_TRUE(!on_screen(popup));
    end_program(p);
}

static void test_menu_without_animations(void) {
    Program p = make_program();
    _CRAnimationsSetWanted(0);
    click_bar(p, 0);
    _CRModernMenuView *view = view_of(p, 0);
    NSWindow *popup = view.window;
    ASSERT_TRUE(popup.alphaValue == 1);
    click_row(view, 0);
    ASSERT_TRUE(!on_screen(popup));
    ASSERT_EQ(p.target.actions, 1);
    /* the setting is read when a menu opens */
    _CRAnimationsSetWanted(1);
    menu_pump();
    click_bar(p, 0);
    ASSERT_TRUE(unseen(view_of(p, 0).window) == fades(p));
    end_program(p);
}

static void test_animations_are_a_setting_of_the_system(void) {
    _CRAnimationsSetWanted(-1);
#ifdef _WIN32
    WINBOOL before = TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &before, 0);
    for (int on = 0; on < 2; on++) {
        SystemParametersInfoW(SPI_SETCLIENTAREAANIMATION, 0, (PVOID)(INT_PTR)on, 0);
        ASSERT_TRUE(_CRAnimationsAreWanted() == (on != 0));
    }
    SystemParametersInfoW(SPI_SETCLIENTAREAANIMATION, 0, (PVOID)(INT_PTR)before, 0);
#else
    GtkSettings *settings = gtk_settings_get_default();
    gboolean before = TRUE;
    g_object_get(settings, "gtk-enable-animations", &before, NULL);
    for (int on = 0; on < 2; on++) {
        g_object_set(settings, "gtk-enable-animations", on, NULL);
        ASSERT_TRUE(_CRAnimationsAreWanted() == (on != 0));
    }
    g_object_set(settings, "gtk-enable-animations", before, NULL);
#endif
    _CRAnimationsSetWanted(0);
}

#endif /* HAS_POPUPS */

void run_modern_animation_tests(void) {
#ifdef HAS_POPUPS
    RUN_TEST(test_menu_not_composited);
    set_composited(YES);
    RUN_TEST(test_menu_fades_in);
    RUN_TEST(test_submenu_fades_in);
    RUN_TEST(test_menu_closes_while_it_fades_in);
    RUN_TEST(test_menu_has_input_from_the_first_picture);
    RUN_TEST(test_menu_changes_to_the_next);
    RUN_TEST(test_menu_opens_while_another_fades);
    RUN_TEST(test_menu_fades_not_over_a_new_window);
    RUN_TEST(test_menu_fades_not_without_its_window);
    RUN_TEST(test_menu_changed_while_it_opens);
    RUN_TEST(test_menu_without_transparency);
    RUN_TEST(test_menu_without_animations);
    RUN_TEST(test_animations_are_a_setting_of_the_system);
    set_composited(NO);
#endif
}
