/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The menus which ApeKitten draws, read from right to left (NSMenu.userInterfaceLayoutDirection): where the direction comes
 * from, what is where in a menu, in the bar and in the search field, the arrow keys, on which side submenus and context menus
 * open, and the menus of a search result. The events are those of the user (menu_events.h), the clock is the test's.
 * Suite "moderndirection", on Windows "modern_direction". With GTK 4, which has no popup windows, only what needs none.
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "test_harness.h"
#include "menu_events.h"
#import "../ApeKitten/AppKit/_CRAppKitInternal.h"
#import "../ApeKitten/AppKit/_CRDrawing.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuController.h"
#import "../ApeKitten/AppKit/_CRModernMenuMetrics.h"
#import "../ApeKitten/AppKit/backend/_crb_drawing.h"
#include <math.h>
#include <stdlib.h>

#define RTL NSUserInterfaceLayoutDirectionRightToLeft
#define LTR NSUserInterfaceLayoutDirectionLeftToRight

static const _CRModernMenuOptions kShadow = { _CRModernMenuStyleShadow, 0, 0, 0 };

/* --- The direction --- */

static void set_application_direction(BOOL rightToLeft) {
#ifdef _WIN32
    [NSBundle crUseLanguage:rightToLeft ? @"he_IL" : nil];
#else
    gtk_widget_set_default_direction(rightToLeft ? GTK_TEXT_DIR_RTL : GTK_TEXT_DIR_LTR);
#endif
}

static void test_direction_of_the_application_and_of_menus(void) {
    [NSApplication sharedApplication];
    ASSERT_EQ(NSApp.userInterfaceLayoutDirection, LTR);
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"M"], *other = [[NSMenu alloc] initWithTitle:@"O"];
    [menu addItemWithTitle:@"Other" action:NULL keyEquivalent:@""].submenu = other;
    ASSERT_EQ(menu.userInterfaceLayoutDirection, LTR);
    set_application_direction(YES);
    NSUserInterfaceLayoutDirection application = NSApp.userInterfaceLayoutDirection, own = menu.userInterfaceLayoutDirection;
    menu.userInterfaceLayoutDirection = LTR;
    NSUserInterfaceLayoutDirection set = menu.userInterfaceLayoutDirection, submenu = other.userInterfaceLayoutDirection;
    set_application_direction(NO);
    ASSERT_EQ(application, RTL);
    ASSERT_EQ(own, RTL);
    ASSERT_EQ(set, LTR);
    ASSERT_EQ(submenu, RTL);

    /* as on macOS: a copy has it, a submenu does not take it over */
    menu.userInterfaceLayoutDirection = RTL;
    ASSERT_EQ(menu.userInterfaceLayoutDirection, RTL);
    ASSERT_EQ(((NSMenu *)[menu copy]).userInterfaceLayoutDirection, RTL);
    ASSERT_EQ(other.userInterfaceLayoutDirection, LTR);
}

#ifdef _WIN32
static void test_direction_of_languages(void) {
    [NSApplication sharedApplication];
    static const struct { const char *language; BOOL rightToLeft; } all[] = {
        { "he", YES }, { "ar_EG", YES }, { "fa-IR", YES }, { "de", NO }, { "az-Arab", YES }, { "ks_Deva_IN", NO }, { "", NO },
    };
    for (size_t i = 0; i < sizeof(all) / sizeof(all[0]); i++) {
        [NSBundle crUseLanguage:@(all[i].language)];
        NSUserInterfaceLayoutDirection direction = NSApp.userInterfaceLayoutDirection;
        [NSBundle crUseLanguage:nil];
        ASSERT_EQ((int)direction, (int)all[i].rightToLeft);
    }
    ASSERT_EQ(NSApp.userInterfaceLayoutDirection, LTR);
}
#endif

/* --- Places beside a rectangle --- */

#define ASSERT_PLACE(rect, side, w, h, px, py, isLeft) do { \
    CRPopupPlacement p_; \
    NSRect r_ = _CRPopupPlaceInArea(rect, NSMakeSize(w, h), (side) | CRPopupSideMirrored, NSMakeRect(10, 0, 1000, 800), &p_); \
    if (r_.origin.x != (px) || r_.origin.y != (py)) fprintf(stderr, "  got %g %g\n", r_.origin.x, r_.origin.y); \
    ASSERT_TRUE(r_.origin.x == (px) && r_.origin.y == (py) && r_.size.width == (w)); \
    ASSERT_EQ((int)p_.left, (int)(isLeft)); \
} while (0)

static void test_direction_of_places(void) {
    /* below: the right edges in line, moved to the right as far as needed */
    ASSERT_PLACE(NSMakeRect(500, 50, 60, 20), CRPopupSideBelow, 200, 300, 360, 70, NO);
    ASSERT_PLACE(NSMakeRect(20, 50, 60, 20), CRPopupSideBelow, 200, 300, 10, 70, NO);
    /* a submenu: to the left, without room there to the right */
    ASSERT_PLACE(NSMakeRect(500, 50, 60, 20), CRPopupSideRight, 200, 300, 300, 50, YES);
    ASSERT_PLACE(NSMakeRect(100, 50, 60, 20), CRPopupSideRight, 200, 300, 160, 50, NO);
    /* at the pointer */
    ASSERT_PLACE(NSMakeRect(500, 50, 1, 0), CRPopupSideAtPoint, 200, 300, 300, 50, YES);
    ASSERT_PLACE(NSMakeRect(100, 50, 1, 0), CRPopupSideAtPoint, 200, 300, 101, 50, NO);
}

/* --- What is where in a menu --- */

typedef struct { int width, height; uint32_t *pixels; } Shot;

static Shot shot_of(NSView *view) {
    Shot shot = { (int)view.frame.size.width, (int)view.frame.size.height, NULL };
    shot.pixels = calloc((size_t)shot.width * (size_t)shot.height, 4);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(shot.pixels, (size_t)shot.width, (size_t)shot.height, 8, (size_t)shot.width * 4, space,
                                           (uint32_t)kCGBitmapByteOrder32Little | (uint32_t)kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    CGContextTranslateCTM(c, 0, shot.height);
    CGContextScaleCTM(c, 1, -1);
    _crb_set_flipped(c, YES);
    _CRGraphicsContextPush(c, view.frame.size.height, YES);
    [view drawRect:view.bounds];
    _CRGraphicsContextPop();
    CGContextRelease(c);
    return shot;
}

static int distance(uint32_t a, uint32_t b) {
    int most = 0;
    for (int shift = 0; shift < 32; shift += 8) most = MAX(most, abs((int)((a >> shift) & 255) - (int)((b >> shift) & 255)));
    return most;
}

/* The first and the last column of a rectangle of the view in which something differs from its upper left pixel; from > to:
   nothing */
typedef struct { int from, to; } Ink;
static Ink ink_in(Shot shot, NSRect r) {
    Ink ink = { INT_MAX, -1 };
    uint32_t background = shot.pixels[(int)NSMinY(r) * shot.width + (int)NSMinX(r)];
    for (int y = (int)NSMinY(r); y < (int)NSMaxY(r) && y < shot.height; y++) {
        for (int x = MAX((int)NSMinX(r), 0); x < (int)NSMaxX(r) && x < shot.width; x++) {
            if (distance(shot.pixels[y * shot.width + x], background) < 40) continue;
            ink.from = MIN(ink.from, x);
            ink.to = MAX(ink.to, x);
        }
    }
    return ink;
}

/* x and width: from the right edge of the menu */
static Ink ink_from_right(Shot shot, _CRModernMenuView *view, NSInteger row, double x, double width) {
    NSRect r = [view rectOfRow:row];
    double right = NSMaxX(view.menuRect);
    return ink_in(shot, NSMakeRect(right - x - width, NSMinY(r) + 4, width, r.size.height - 8));
}

static NSMenuItem *add_row(NSMenu *menu, NSString *title, NSString *key) {
    NSMenuItem *item = [menu addItemWithTitle:title action:NULL keyEquivalent:key];
    item.keyEquivalentModifierMask = NSEventModifierFlagControl;
    return item;
}

static _CRModernMenuView *view_of(NSMenu *menu, BOOL rightToLeft) {
    [NSApplication sharedApplication];
    menu.autoenablesItems = NO;
    _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc]
        initWithRows:[_CRModernMenuRow rowsOfMenu:menu contextView:nil askDelegate:NO] options:kShadow];
    layout.rightToLeft = rightToLeft;
    return [[_CRModernMenuView alloc] initWithMenuLayout:layout level:0];
}

static void test_direction_of_the_columns(void) {
    render_prepare_colours();
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"M"];
    add_row(menu, @"HHH", @"s").state = NSControlStateValueOn;
    add_row(menu, @"A title which is longer", @"").image =
        [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            [NSColor.redColor setFill];
            NSRectFill(rect);
            return YES;
        }];
    add_row(menu, @"More", @"").submenu = [[NSMenu alloc] initWithTitle:@"S"];
    add_row(menu, @"\u05D4\u05D4\u05D4", @""); /* HE three times: a letter as wide as its advance, nearly */

    _CRModernMenuView *view = view_of(menu, YES), *plain = view_of(menu, NO);
    _CRModernMenuLayout *layout = view.menuLayout;
    ASSERT_TRUE(layout.rightToLeft && !plain.menuLayout.rightToLeft);
    ASSERT_TRUE(NSEqualSizes(layout.size, plain.menuLayout.size));
    Shot shot = shot_of(view), before = shot_of(plain);
    double right = NSMaxX(view.menuRect), titleX = layout.titleX;

    /* the titles begin at the right, in every script */
    for (NSInteger row = 0; row < 4; row++) {
        Ink title = ink_from_right(shot, view, row, titleX - 2, 60);
        ASSERT_TRUE(title.to >= right - titleX - 5 && title.to <= right - titleX);
    }
    /* the check mark and the icon before them */
    Ink check = ink_from_right(shot, view, 0, layout.checkX - 2, 16);
    ASSERT_TRUE(check.to - check.from >= 6 && check.to <= right - layout.checkX);
    ASSERT_TRUE(ink_from_right(shot, view, 1, layout.checkX - 2, 14).to < 0);
    Ink icon = ink_from_right(shot, view, 1, layout.iconX - 4, 24);
    ASSERT_EQ(icon.to, (int)(right - layout.iconX) - 1);
    ASSERT_EQ(icon.from, (int)(right - layout.iconX) - 16);
    /* the shortcut ends the row at the left */
    Ink key = ink_from_right(shot, view, 0, layout.trailingX - layout.shortcutWidth - 2, layout.shortcutWidth + 6);
    ASSERT_TRUE(key.from >= right - layout.trailingX && key.from <= right - layout.trailingX + 2);
    /* and the arrow, which is turned: the picture of the other direction in a mirror */
    ASSERT_TRUE(ink_from_right(shot, view, 2, layout.trailingX - 12, 14).to >= 0);
    NSRect row = [view rectOfRow:2];
    int width = shot.width;
    for (int y = (int)NSMinY(row) + 4; y < (int)NSMaxY(row) - 4; y++) {
        for (int x = (int)(right - layout.trailingX); x < (int)(right - layout.trailingX) + 12; x++) {
            ASSERT_TRUE(distance(shot.pixels[y * width + x], before.pixels[y * width + width - 1 - x]) < 30);
        }
    }
    free(shot.pixels);
    free(before.pixels);
}

/* A full stop at the end of a sentence in Hebrew is at its left */
static void test_direction_of_a_title(void) {
    render_prepare_colours();
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"M"];
    add_row(menu, @"\u05D4\u05D4", @"");
    add_row(menu, @"\u05D4\u05D4...", @"");
    add_row(menu, @"HH", @"");
    add_row(menu, @"HH...", @"");
    _CRModernMenuView *view = view_of(menu, YES);
    Shot shot = shot_of(view);
    Ink ink[4];
    for (NSInteger i = 0; i < 4; i++) ink[i] = ink_from_right(shot, view, i, view.menuLayout.titleX - 2, 80);
    free(shot.pixels);
    ASSERT_TRUE(abs(ink[1].to - ink[0].to) <= 1 && ink[1].from < ink[0].from - 4);
    ASSERT_TRUE(ink[3].from < ink[2].from - 4); /* (a sentence in Latin letters ends at the right, and that is at the edge) */
    ASSERT_TRUE(ink[3].to > view.menuRect.origin.x + view.menuRect.size.width - view.menuLayout.titleX - 5);
}

static void test_direction_of_long_titles_and_marks(void) {
    render_prepare_colours();
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"M"];
    for (int i = 0; i < 20; i++) add_row(menu, @"HHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHH", @"");
    _CRModernMenuOptions options = { _CRModernMenuStyleShadow, 200, 200, 206 };
    _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc]
        initWithRows:[_CRModernMenuRow rowsOfMenu:menu contextView:nil askDelegate:NO] options:options];
    layout.rightToLeft = YES;
    ASSERT_TRUE([layout layoutWithHeight:100].rightToLeft);
    /* the mark of a menu which scrolls is at the left */
    ASSERT_TRUE(NSMinX([layout scrollBarAtOffset:0]) == 1 + 2);
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout level:0];
    Shot shot = shot_of(view);
    Ink title = ink_from_right(shot, view, 0, 2, 190);
    free(shot.pixels);
    ASSERT_TRUE(title.from >= NSMinX(view.menuRect) + 14 && title.to <= NSMaxX(view.menuRect) - 14);

    /* the labels of the access keys are beside the right edge */
    NSMenu *two = [[NSMenu alloc] initWithTitle:@"M"];
    add_row(two, @"One", @"");
    view = view_of(two, YES);
    view.accessKeys = @[ @"O" ];
    shot = shot_of(view);
    NSRect row = [view rectOfRow:0];
    uint32_t label = shot.pixels[(int)NSMidY(row) * shot.width + (int)NSMaxX(view.menuRect) - 3];
    uint32_t other = shot.pixels[(int)NSMidY(row) * shot.width + (int)NSMinX(view.menuRect) + 2];
    free(shot.pixels);
    ASSERT_TRUE(distance(label, 0xFF767676) < 4);
    ASSERT_TRUE(distance(other, 0xFF767676) > 40);
}

/* A narrow view is at the beginning of its row; what it draws is its own */
static void test_direction_of_a_view(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"M"];
    add_row(menu, @"One", @"");
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 40, 20)];
    add_row(menu, @"View", @"").view = view;
    _CRModernMenuView *shown = view_of(menu, YES);
    NSRect at = [view.superview convertRect:view.frame toView:shown];
    ASSERT_DOUBLE_EQ(NSMaxX(at), NSMaxX([shown rectOfRow:1]), 0);
    ASSERT_DOUBLE_EQ(at.size.width, 40, 0);
    [shown giveViewsBack];
}

static NSMenu *bar_menu(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Main"];
    for (NSString *title in @[ @"File", @"Edit", @"View" ]) {
        NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
        add_row(submenu, @"One", @"");
        add_row(menu, title, @"").submenu = submenu;
    }
    menu.userInterfaceLayoutDirection = RTL;
    return menu;
}

static void test_direction_of_the_bar(void) {
    [NSApplication sharedApplication];
    _CRModernMenuBarLayout *bar = [[_CRModernMenuBarLayout alloc] initWithMenu:bar_menu() width:600 askDelegate:NO];
    ASSERT_TRUE(bar.rightToLeft);
    ASSERT_EQ((int)bar.items.count, 3);
    ASSERT_STR_EQ(bar.items[0].title.UTF8String, "File");
    ASSERT_DOUBLE_EQ(NSMaxX(bar.items[0].frame), 600 - CR_MM_BAR_MARGIN, 0);
    ASSERT_DOUBLE_EQ(NSMaxX(bar.items[1].frame), NSMinX(bar.items[0].frame) - CR_MM_BAR_ITEM_GAP, 0);
    ASSERT_EQ((int)[bar itemAtPoint:NSMakePoint(590, 10)], 0);
    /* what doesn't fit is at the left */
    _CRModernMenuBarLayout *small = [bar layoutWithWidth:110];
    ASSERT_TRUE(small.rightToLeft && small.items.lastObject.item == nil);
    ASSERT_TRUE(NSMinX(small.items.lastObject.frame) >= 0);
    ASSERT_TRUE(small.items.count > 1 && NSMaxX(small.items.lastObject.frame) <= NSMinX(small.items[0].frame));
}

static void test_direction_of_the_search_field(void) {
    render_prepare_colours();
    _CRModernMenuSearchBar *bar = [[_CRModernMenuSearchBar alloc] initWithFrame:NSMakeRect(0, 0, 400, 40)];
    bar.field.stringValue = @"a";
    NSRect field = bar.field.frame, button = bar.clearButtonRect;
    bar.rightToLeft = YES;
    ASSERT_DOUBLE_EQ(NSMinX(bar.field.frame), 400 - NSMaxX(field), 0);
    ASSERT_DOUBLE_EQ(NSMinX(bar.clearButtonRect), 400 - NSMaxX(button), 0);
    ASSERT_EQ((int)bar.field.alignment, (int)NSTextAlignmentRight);
    [bar setFrameSize:NSMakeSize(300, 40)];
    ASSERT_DOUBLE_EQ(NSMinX(bar.field.frame), NSMaxX(bar.clearButtonRect), 0);
}

#ifdef HAS_POPUPS

/* --- In a window --- */

static NSTimeInterval test_clock(void) { return 100.0; }
static int g_performed;

@interface CRDirectionTestTarget : NSObject
@end
@implementation CRDirectionTestTarget
- (void)act:(id)sender { (void)sender; g_performed++; }
@end

static CRDirectionTestTarget *g_target;
static NSWindow *g_window;

static NSMenu *add_menu(NSMenu *menu, NSString *title) {
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
    [menu addItemWithTitle:title action:NULL keyEquivalent:@""].submenu = submenu;
    return submenu;
}
static void add_command(NSMenu *menu, NSString *title) {
    [menu addItemWithTitle:title action:@selector(act:) keyEquivalent:@""].target = g_target;
}

/* File: More > (Deep > (Zebra), Two), Close;  Edit: Copy;  Help: Contents */
static void begin(void) {
    render_prepare_colours();
    g_performed = 0;
    _CRModernMenuResetForTests(-1);
    CRSetModernMenusEnabled(YES);
    _CRModernMenuClock = test_clock;
    set_application_direction(YES);
    g_target = [[CRDirectionTestTarget alloc] init];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"], *file = add_menu(main, @"File"), *more = add_menu(file, @"More");
    add_command(add_menu(more, @"Deep"), @"Zebra");
    add_command(more, @"Two");
    add_command(file, @"Close");
    add_command(add_menu(main, @"Edit"), @"Copy");
    NSMenu *help = add_menu(main, @"Help");
    add_command(help, @"Contents");
    NSApp.mainMenu = main;
    NSApp.helpMenu = help;
    g_window = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 200, 400, 200)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    g_window.releasedWhenClosed = NO;
    [g_window setFrameTopLeftPoint:NSMakePoint(300, NSMaxY(NSScreen.mainScreen.frame) - 40)];
    render_make_key(g_window);
    menu_pump();
}

static void end(void) {
    [g_window close];
    g_window = nil;
    NSApp.helpMenu = nil;
    NSApp.mainMenu = nil;
    set_application_direction(NO);
    menu_pump();
    _CRModernMenuClock = NULL;
    _CRModernMenuResetForTests(-1);
}

static _CRModernMenuController *controller(void) { return [g_window _modernMenu]; }
static int open_menus(void) { return (int)controller().menuViews.count; }
static int focused(int level) { return (int)controller().menuViews[(NSUInteger)level].focusedRow; }
static NSPoint middle(NSRect r) { return NSMakePoint(floor(NSMidX(r)), floor(NSMidY(r))); }

static void click_bar(NSUInteger item) {
    _CRModernMenuBarView *bar = controller().bar;
    NSPoint at = middle(bar.barLayout.items[item].frame);
    user_act(bar, at, MOVE, 0);
    user_act(bar, at, DOWN, 1);
    user_act(bar, at, UP, 1);
    menu_pump();
}

/* On the screen (the scale is 1) */
static NSRect on_screen(NSView *view, NSRect rect) {
    int x = 0, y = 0;
#ifdef _WIN32
    int dx = 0, dy = 0;
    window_origin(view.window, &x, &y);
    _cr_win32_view_origin(_cr_win32_view([view _peer]), &dx, &dy);
    return NSMakeRect(x + dx + rect.origin.x, y + dy + rect.origin.y, rect.size.width, rect.size.height);
#else
    GtkWidget *w = [view _gtkWidget], *top = gtk_widget_get_toplevel(w);
    double dx = 0, dy = 0;
    gdk_window_get_origin(gtk_widget_get_window(top), &x, &y);
    _cr_gtk_translate_point(w, top, rect.origin.x, rect.origin.y, &dx, &dy);
    return NSMakeRect(x + dx, y + dy, rect.size.width, rect.size.height);
#endif
}
static NSRect menu_on_screen(_CRModernMenuView *view) { return on_screen(view, view.menuRect); }

static void test_direction_of_open_menus(void) {
    begin();
    _CRModernMenuBarView *bar = controller().bar;
    ASSERT_TRUE(bar.barLayout.rightToLeft);
    click_bar(0);
    ASSERT_EQ(open_menus(), 1);
    _CRModernMenuView *file = controller().menuViews[0];
    ASSERT_TRUE(file.menuLayout.rightToLeft);
    /* its right edge is that of its title */
    ASSERT_DOUBLE_EQ(NSMaxX(menu_on_screen(file)), NSMaxX(on_screen(bar, bar.barLayout.items[0].frame)), 1);
    user_key(g_window, UserKeyDown, 0);
    user_key(g_window, UserKeyLeft, 0);
    menu_pump();
    ASSERT_EQ(open_menus(), 2);
    ASSERT_DOUBLE_EQ(NSMaxX(menu_on_screen(controller().menuViews[1])), NSMinX(menu_on_screen(file)) + CR_MM_SUBMENU_OVERLAP, 1);
    end();
}

static void test_direction_of_the_arrow_keys(void) {
    begin();
    user_key(g_window, UserKeyF10, 0);
    ASSERT_EQ((int)controller().bar.focusedItem, 0);
    user_key(g_window, UserKeyLeft, 0);
    ASSERT_EQ((int)controller().bar.focusedItem, 1);
    user_key(g_window, UserKeyRight, 0);
    ASSERT_EQ((int)controller().bar.focusedItem, 0);
    user_key(g_window, UserKeyDown, 0);
    ASSERT_EQ(open_menus(), 1);
    ASSERT_EQ(focused(0), 0);
    /* Left goes into a submenu, Right back */
    user_key(g_window, UserKeyLeft, 0);
    ASSERT_EQ(open_menus(), 2);
    ASSERT_EQ(focused(1), 0);
    user_key(g_window, UserKeyRight, 0);
    ASSERT_EQ(open_menus(), 1);
    ASSERT_EQ(focused(0), 0);
    /* and beyond that along the bar */
    user_key(g_window, UserKeyRight, 0);
    ASSERT_EQ((int)controller().bar.openItem, 2);
    user_key(g_window, UserKeyRight, 0);
    ASSERT_EQ((int)controller().bar.openItem, 1);
    user_key(g_window, UserKeyLeft, 0);
    ASSERT_EQ((int)controller().bar.openItem, 2);
    /* Tab goes on in the order of the titles */
    user_key(g_window, UserKeyLeft, 0);
    ASSERT_EQ((int)controller().bar.openItem, 0);
    user_key(g_window, UserKeyTab, 0);
    ASSERT_EQ((int)controller().bar.openItem, 1);
    end();
}

/* A menu with a direction of its own in a program with the other one */
static void test_direction_of_one_menu(void) {
    begin();
    NSMenu *file = NSApp.mainMenu.itemArray[0].submenu;
    file.userInterfaceLayoutDirection = LTR;
    menu_pump();
    click_bar(0);
    ASSERT_EQ(open_menus(), 1);
    ASSERT_TRUE(!controller().menuViews[0].menuLayout.rightToLeft && controller().bar.barLayout.rightToLeft);
    user_key(g_window, UserKeyDown, 0);
    user_key(g_window, UserKeyRight, 0);
    menu_pump();
    ASSERT_EQ(open_menus(), 2);
    ASSERT_TRUE(controller().menuViews[1].menuLayout.rightToLeft);
    ASSERT_DOUBLE_EQ(NSMinX(menu_on_screen(controller().menuViews[1])),
                     NSMaxX(menu_on_screen(controller().menuViews[0])) - CR_MM_SUBMENU_OVERLAP, 1);
    end();
}

static void test_direction_of_a_context_menu(void) {
    begin();
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"C"];
    add_command(menu, @"One");
    add_command(menu, @"Two");
    NSView *content = g_window.contentView;
    __block NSRect shown = NSZeroRect;
    __block BOOL rightToLeft = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        _CRPopupSession *session = [_CRPopupSession currentSession];
        _CRModernMenuView *view = (_CRModernMenuView *)session.popups.firstObject.contentView;
        if ([view isKindOfClass:[_CRModernMenuView class]]) {
            shown = menu_on_screen(view);
            rightToLeft = view.menuLayout.rightToLeft;
        }
        [session end];
    });
    NSEvent *event = [[NSEvent alloc] init];
    event.type = NSEventTypeRightMouseDown;
    event.window = g_window;
    event.locationInWindow = NSMakePoint(350, 100);
    [NSMenu popUpContextMenu:menu withEvent:event forView:content];
    ASSERT_TRUE(rightToLeft);
    ASSERT_DOUBLE_EQ(NSMaxX(shown), NSMinX(on_screen(content, content.bounds)) + 350, 1);
    end();
}

static void test_direction_of_a_search_result(void) {
    begin();
    click_bar(2);
    ASSERT_TRUE(controller().search.bar.rightToLeft);
    for (const char *text = "zeb"; *text; text++) user_type(g_window, *text);
    menu_pump();
    user_key(g_window, UserKeyDown, 0);
    menu_pump();
    _CRModernMenuResult *result = controller().shownResult;
    ASSERT_EQ((int)result.menuViews.count, 3);
    NSRect results = menu_on_screen(controller().menuViews[0]);
    for (_CRModernMenuView *view in result.menuViews) {
        ASSERT_TRUE(view.menuLayout.rightToLeft);
        ASSERT_TRUE(NSIsEmptyRect(NSIntersectionRect(menu_on_screen(view), results)));
    }
    /* the arrow is at the left edge of the last menu and points right */
    NSView *marker = result.markerView;
    ASSERT_TRUE(marker != nil);
    NSRect arrow = on_screen(marker, marker.bounds), last = menu_on_screen(result.menuViews.lastObject);
    ASSERT_DOUBLE_EQ(NSMaxX(arrow), NSMinX(last) + CR_MM_MARKER_OVERLAP, 1);
    Shot shot = shot_of(marker);
    int middleRow = shot.height / 2;
    uint32_t tip = shot.pixels[middleRow * shot.width + shot.width - 3], corner = shot.pixels[3 * shot.width - 3];
    free(shot.pixels);
    ASSERT_TRUE((tip >> 24) > 200);
    ASSERT_EQ((int)(corner >> 24), 0);
    /* (a piece's outline is what the backend cuts out: the tip is in it at the right) */
    NSPoint first = controller().session.pieces.lastObject.outline.firstObject.pointValue;
    ASSERT_DOUBLE_EQ(first.x, CR_MM_MARKER_WIDTH, 0);
    user_key(g_window, UserKeyReturn, 0);
    menu_pump();
    ASSERT_EQ(g_performed, 1);
    end();
}

#endif /* HAS_POPUPS */

void run_modern_direction_tests(void) {
    RUN_TEST(test_direction_of_the_application_and_of_menus);
#ifdef _WIN32
    RUN_TEST(test_direction_of_languages);
#endif
    RUN_TEST(test_direction_of_places);
    RUN_TEST(test_direction_of_the_columns);
    RUN_TEST(test_direction_of_a_title);
    RUN_TEST(test_direction_of_long_titles_and_marks);
    RUN_TEST(test_direction_of_a_view);
    RUN_TEST(test_direction_of_the_bar);
    RUN_TEST(test_direction_of_the_search_field);
#ifdef HAS_POPUPS
    RUN_TEST(test_direction_of_open_menus);
    RUN_TEST(test_direction_of_the_arrow_keys);
    RUN_TEST(test_direction_of_one_menu);
    RUN_TEST(test_direction_of_a_context_menu);
    RUN_TEST(test_direction_of_a_search_result);
#endif
}
