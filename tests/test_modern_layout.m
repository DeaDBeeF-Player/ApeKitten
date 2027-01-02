/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * How the menus which ApeKitten draws itself look: where the rows and the items of the bar are, scrolling, the curve of the
 * animation, and single pixels of what the views draw into a bitmap, without a window. On all backends.
 * The numbers are those of WinUI, measured in the menus of a Windows 11 program, or our own, where the menus are smaller
 * (_CRModernMenuMetrics.h says which); they are written out here, not taken from that file.
 * Suite "modern_layout" ("modernlayout" on GTK). With CR_TEST_SHOTS (a folder) pictures are written there.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import <AppKit/CRModernMenu.h>
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuContrast.h"
#import "../ApeKitten/AppKit/_CRModernMenuLayout.h"
#import "../ApeKitten/AppKit/_CRModernMenuResult.h"
#import "../ApeKitten/AppKit/_CRModernMenuSearch.h"
#import "../ApeKitten/AppKit/_CRModernMenuView.h"
#import "../ApeKitten/AppKit/_CRDrawing.h"
#import "../ApeKitten/AppKit/_CREvents.h"
#import "../ApeKitten/AppKit/backend/_crb_drawing.h"
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <zlib.h>
#ifdef CR_GTK
#include <cairo.h>
#endif

static const _CRModernMenuOptions kShadow = { _CRModernMenuStyleShadow, 0, 0, 0 };
static const _CRModernMenuOptions kPlain = { _CRModernMenuStylePlain, 0, 0, 0 };
static const _CRModernMenuOptions kContrast = { _CRModernMenuStyleContrast, 0, 0, 0 };

/* --- Menus to look at --- */

static NSMenuItem *add(NSMenu *menu, NSString *title, NSString *key, NSUInteger modifiers) {
    NSMenuItem *item = [menu addItemWithTitle:title action:NULL keyEquivalent:key];
    item.keyEquivalentModifierMask = modifiers;
    return item;
}

#define CTRL NSEventModifierFlagControl
#define SHIFT NSEventModifierFlagShift
#define ALT NSEventModifierFlagOption

static NSMenuItem *add_submenu(NSMenu *menu, NSString *title, NSMenu *submenu) {
    NSMenuItem *item = add(menu, title, @"", 0);
    item.submenu = submenu;
    return item;
}

static NSMenu *file_menu(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"File"];
    add(menu, @"New tab", @"n", CTRL);
    add(menu, @"New window", @"n", CTRL | SHIFT);
    add(menu, @"New Markdown tab", @"", 0);
    add(menu, @"Open", @"o", CTRL);
    NSMenu *recent = [[NSMenu alloc] initWithTitle:@"Recent"];
    add(recent, @"sample.txt", @"", 0);
    add_submenu(menu, @"Recent", recent);
    add(menu, @"Save", @"s", CTRL);
    add(menu, @"Save as", @"s", CTRL | SHIFT);
    add(menu, @"Save all", @"s", CTRL | ALT);
    [menu addItem:[NSMenuItem separatorItem]];
    add(menu, @"Page setup", @"", 0);
    add(menu, @"Print", @"p", CTRL);
    [menu addItem:[NSMenuItem separatorItem]];
    add(menu, @"Close tab", @"w", CTRL);
    add(menu, @"Close window", @"w", CTRL | SHIFT);
    add(menu, @"Exit", @"", 0);
    return menu;
}

static NSMenu *zoom_menu(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Zoom"];
    add(menu, @"Zoom in", @"+", CTRL);
    add(menu, @"Zoom out", @"-", CTRL);
    add(menu, @"Restore default zoom", @"0", CTRL);
    return menu;
}

static NSMenu *view_menu(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"View"];
    add_submenu(menu, @"Zoom", zoom_menu());
    add(menu, @"Status bar", @"", 0).state = NSControlStateValueOn;
    add(menu, @"Word wrap", @"", 0).state = NSControlStateValueOn;
    NSMenu *markdown = [[NSMenu alloc] initWithTitle:@"Markdown"];
    add(markdown, @"Formatted", @"", 0);
    add_submenu(menu, @"Markdown", markdown).enabled = NO;
    return menu;
}

static NSMenu *main_menu(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Main"];
    add_submenu(menu, @"File", file_menu());
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    add(edit, @"Undo", @"z", CTRL);
    add_submenu(menu, @"Edit", edit);
    add_submenu(menu, @"View", view_menu());
    return menu;
}

static NSArray<_CRModernMenuRow *> *rows_of(NSMenu *menu) {
    [NSApplication sharedApplication];
    return [_CRModernMenuRow rowsOfMenu:menu contextView:nil askDelegate:YES];
}

static _CRModernMenuLayout *layout_of(NSMenu *menu, _CRModernMenuOptions options) {
    return [[_CRModernMenuLayout alloc] initWithRows:rows_of(menu) options:options];
}

/* Rows of 26 points without anything special: count, and which of them are disabled (bits) */
static _CRModernMenuLayout *simple_layout(int count, unsigned disabled, _CRModernMenuOptions options) {
    [NSApplication sharedApplication];
    NSMutableArray<_CRModernMenuRow *> *rows = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        [rows addObject:[_CRModernMenuRow rowWithTitle:[NSString stringWithFormat:@"Row %d", i] path:nil shortcut:nil
                                               enabled:!(disabled >> i & 1)]];
    }
    return [[_CRModernMenuLayout alloc] initWithRows:rows options:options];
}

static double text_width(NSString *text, double size) {
    return ceil(_CRModernMenuTextWidth(text, size) - 0.01);
}

/* --- Rows and columns --- */

static void test_heights_of_the_file_menu(void) {
    _CRModernMenuLayout *layout = layout_of(file_menu(), kShadow);
    ASSERT_EQ(layout.rows.count, 15);
    /* the border and 2 free, rows of 26, separators of 3 */
    static const int top[15] = { 3, 29, 55, 81, 107, 133, 159, 185, 211, 214, 240, 266, 269, 295, 321 };
    for (NSUInteger i = 0; i < 15; i++) {
        ASSERT_DOUBLE_EQ(NSMinY(layout.rows[i].frame), top[i], 0);
        ASSERT_DOUBLE_EQ(NSMaxY(layout.rows[i].frame), i < 14 ? top[i + 1] : 347, 0);
        ASSERT_DOUBLE_EQ(NSMinX(layout.rows[i].frame), 1, 0);
        ASSERT_DOUBLE_EQ(layout.rows[i].frame.size.width, layout.size.width - 2, 0);
    }
    ASSERT_DOUBLE_EQ(layout.size.height, 350, 0);
    /* the highlight of the second row: 22 high */
    NSRect highlight = [layout highlightOfRow:1];
    ASSERT_DOUBLE_EQ(NSMinY(highlight), 31, 0);
    ASSERT_DOUBLE_EQ(NSMaxY(highlight), 53, 0);
    ASSERT_DOUBLE_EQ(NSMinX(highlight), 5, 0);
    ASSERT_DOUBLE_EQ(NSMaxX(highlight), layout.size.width - 5, 0);
}

static void test_heights_of_a_menu_without_shortcuts(void) {
    _CRModernMenuLayout *layout = layout_of(view_menu(), kShadow);
    for (_CRModernMenuRow *row in layout.rows) ASSERT_DOUBLE_EQ(row.frame.size.height, 26, 0);
    ASSERT_DOUBLE_EQ(layout.size.height, 4 * 26 + 6, 0);
    /* and is not lower than 32 */
    ASSERT_DOUBLE_EQ(simple_layout(0, 0, kShadow).size.height, 32, 0);
}

static void test_columns(void) {
    _CRModernMenuLayout *file = layout_of(file_menu(), kShadow);
    ASSERT_DOUBLE_EQ(file.titleX, 15, 0); /* the border, 4 beside the highlight, 10 in it */
    ASSERT_DOUBLE_EQ(file.trailingX, file.size.width - 15, 0);
    double shortcut = text_width(@"Ctrl+Shift+W", 11);
    ASSERT_DOUBLE_EQ(file.shortcutWidth, shortcut, 0);
    /* 24 between the longest title and the column of the shortcuts, also where the longest title has no shortcut */
    double width = 15 + text_width(@"New Markdown tab", 13) + 24 + shortcut + 15;
    ASSERT_DOUBLE_EQ(file.size.width, fmax(width, 215), 0);
    ASSERT_DOUBLE_EQ([file titleEndOfRow:0], file.size.width - 15 - shortcut - 24, 0);
    ASSERT_DOUBLE_EQ([file titleEndOfRow:4], file.size.width - 15 - 12 - 24, 0); /* the arrow of a submenu */

    _CRModernMenuLayout *view = layout_of(view_menu(), kShadow);
    ASSERT_DOUBLE_EQ(view.checkX, 15, 0);
    ASSERT_DOUBLE_EQ(view.titleX, 15 + 28, 0);
    ASSERT_DOUBLE_EQ(view.size.width, 215, 0);

    NSMenu *icons = [[NSMenu alloc] initWithTitle:@""];
    add(icons, @"Icon", @"", 0).image = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
    add(icons, @"None", @"", 0);
    _CRModernMenuLayout *layout = layout_of(icons, kShadow);
    ASSERT_DOUBLE_EQ(layout.iconX, 15, 0);
    ASSERT_DOUBLE_EQ(layout.titleX, 15 + 28, 0);
    [icons itemAtIndex:1].state = NSControlStateValueOn;
    layout = layout_of(icons, kShadow);
    ASSERT_DOUBLE_EQ(layout.checkX, 15, 0);
    ASSERT_DOUBLE_EQ(layout.iconX, 15 + 28, 0);
    ASSERT_DOUBLE_EQ(layout.titleX, 15 + 56, 0);
}

static void test_the_width_has_limits(void) {
    _CRModernMenuOptions options = kShadow;
    options.minimumWidth = 500;
    ASSERT_DOUBLE_EQ(layout_of(view_menu(), options).size.width, 500, 0);
    options = kShadow;
    options.maximumWidth = 100;
    _CRModernMenuLayout *narrow = layout_of(file_menu(), options);
    ASSERT_DOUBLE_EQ(narrow.size.width, 100, 0);
    ASSERT_DOUBLE_EQ(narrow.trailingX, 85, 0);
    ASSERT_TRUE([narrow titleEndOfRow:0] >= narrow.titleX);
}

@interface CRModernLayoutTarget : NSObject <NSMenuDelegate>
@property (nonatomic) int updates;
@end
@implementation CRModernLayoutTarget
- (void)menuNeedsUpdate:(NSMenu *)menu {
    self.updates++;
    [menu itemAtIndex:0].title = @"Updated";
}
- (void)act:(id)sender { (void)sender; }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    item.state = NSControlStateValueMixed;
    return NO;
}
@end

static void test_rows_follow_the_menu(void) {
    CRModernLayoutTarget *target = [CRModernLayoutTarget new];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.delegate = target;
    add(menu, @"", @"", 0);
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItem:[NSMenuItem separatorItem]]; /* two are one */
    add(menu, @"Hidden", @"", 0).hidden = YES;
    NSMenuItem *validated = add(menu, @"Two\nlines", @"", 0);
    validated.target = target;
    validated.action = @selector(act:);
    NSMenuItem *open = add(menu, @"", @"", 0);
    open.submenu = [[NSMenu alloc] initWithTitle:@"From the submenu"];
    add(open.submenu, @"x", @"", 0);
    [menu addItem:[NSMenuItem separatorItem]]; /* not at the end */

    NSArray<_CRModernMenuRow *> *rows = rows_of(menu);
    ASSERT_EQ(target.updates, 1);
    ASSERT_EQ(rows.count, 4);
    ASSERT_STR_EQ(rows[0].title.UTF8String, "Updated");
    ASSERT_TRUE(rows[0].item == [menu itemAtIndex:0] && rows[0].enabled && rows[0].selectable);
    ASSERT_EQ(rows[1].kind, _CRModernMenuRowSeparator);
    ASSERT_TRUE(!rows[1].selectable);
    ASSERT_STR_EQ(rows[2].title.UTF8String, "Two lines");
    ASSERT_TRUE(!rows[2].enabled && !rows[2].selectable);
    ASSERT_EQ(rows[2].state, NSControlStateValueMixed);
    ASSERT_STR_EQ(rows[3].title.UTF8String, "From the submenu");
    ASSERT_TRUE(rows[3].hasSubmenu);
    [_CRModernMenuRow rowsOfMenu:menu contextView:nil askDelegate:NO];
    ASSERT_EQ(target.updates, 1);
}

static void test_texts_of_shortcuts(void) {
    [NSApplication sharedApplication];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
#define ASSERT_SHORTCUT(key, modifiers, text) \
    ASSERT_STR_EQ(_CRMenuItemShortcutText(add(menu, @"", key, modifiers)).UTF8String, text)
    ASSERT_SHORTCUT(@"n", CTRL, "Ctrl+N");
    ASSERT_SHORTCUT(@"N", CTRL, "Ctrl+Shift+N");
    ASSERT_SHORTCUT(@"s", CTRL | ALT, "Ctrl+Alt+S");
    ASSERT_SHORTCUT(@"\r", ALT, "Alt+Enter");
    ASSERT_SHORTCUT(@"0", CTRL, "Ctrl+0");
    unichar keys[] = { NSF5FunctionKey, NSDeleteFunctionKey, NSInsertFunctionKey };
    ASSERT_SHORTCUT([NSString stringWithCharacters:keys length:1], 0, "F5");
    ASSERT_SHORTCUT([NSString stringWithCharacters:keys + 1 length:1], SHIFT, "Shift+Del");
    ASSERT_SHORTCUT([NSString stringWithCharacters:keys + 2 length:1], 0, "Ins");
#ifdef _WIN32
    ASSERT_SHORTCUT(@"e", NSEventModifierFlagCommand, "Win+E");
#else
    ASSERT_SHORTCUT(@"e", NSEventModifierFlagCommand, "Super+E");
#endif
    ASSERT_TRUE(_CRMenuItemShortcutText(add(menu, @"", @"", CTRL)) == nil);
}

/* As on macOS the search in the Help menu has it, and an item of the main menu doesn't show it */
static void test_the_shortcut_of_the_search_is_not_shown(void) {
    [NSApplication sharedApplication];
    NSMenu *before = NSApp.mainMenu, *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *help = [[NSMenu alloc] initWithTitle:@"Help"], *other = [[NSMenu alloc] initWithTitle:@"Other"];
    NSMenuItem *helpItem = add_submenu(main, @"Help", help);
    add_submenu(add_submenu(main, @"Edit", [[NSMenu alloc] initWithTitle:@"Edit"]).submenu, @"More", other);
    const struct { NSString *key; NSUInteger flags; const char *text; BOOL ofSearch; } keys[] = {
        { @"?", CTRL, "Ctrl+?", YES },
        { @"?", CTRL | SHIFT, "Ctrl+Shift+?", YES },
        { @"/", CTRL | SHIFT, "Ctrl+Shift+/", YES },
        { @"/", CTRL, "Ctrl+/", NO },
        { @"?", CTRL | ALT, "Ctrl+Alt+?", NO },
    };
    enum { InUse, NotInUse, NoHelpMenu, HelpHidden, HelpElsewhere, Cases };
    for (int which = 0; which < Cases; which++) {
        _CRModernMenuResetForTests(which != NotInUse);
        CRSetModernMenusEnabled(YES);
        NSApp.mainMenu = main;
        NSApp.helpMenu = which == NoHelpMenu ? nil : which == HelpElsewhere ? [[NSMenu alloc] initWithTitle:@"Help"] : help;
        helpItem.hidden = which == HelpHidden;
        for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
            NSMenu *menus[] = { help, other };
            for (int m = 0; m < 2; m++) {
                NSMenuItem *item = add(menus[m], @"Probe", keys[i].key, keys[i].flags);
                NSString *text = _CRMenuItemShortcutText(item);
                ASSERT_STR_EQ(text.UTF8String ?: "none", keys[i].ofSearch && which == InUse ? "none" : keys[i].text);
            }
            /* a menu which is not in the main menu */
            NSMenu *context = [[NSMenu alloc] initWithTitle:@""];
            ASSERT_STR_EQ(_CRMenuItemShortcutText(add(context, @"", keys[i].key, keys[i].flags)).UTF8String, keys[i].text);
        }
    }
    NSApp.helpMenu = nil;
    NSApp.mainMenu = before;
    _CRModernMenuResetForTests(-1);
}

/* A search field above results, and a message */
static void test_rows_which_are_not_from_the_menu(void) {
    [NSApplication sharedApplication];
    NSView *field = [[NSView alloc] initWithFrame:NSZeroRect];
    NSMenuItem *item = add(file_menu(), @"Simple", @"", 0);
    _CRModernMenuRow *result = [_CRModernMenuRow rowWithTitle:@"Simple Playlist" path:@"View \u203A Layouts" shortcut:@"Ctrl+1"
                                                      enabled:YES];
    result.item = item;
    NSArray *rows = @[ [_CRModernMenuRow rowWithView:field height:40], [_CRModernMenuRow separatorRow], result,
                       [_CRModernMenuRow rowWithTitle:@"No Results Found" path:nil shortcut:nil enabled:NO] ];
    _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc] initWithRows:rows options:kShadow];
    ASSERT_DOUBLE_EQ(layout.rows[0].frame.size.height, 40, 0);
    ASSERT_DOUBLE_EQ(NSMinY(layout.rows[2].frame), 3 + 40 + 3, 0);
    ASSERT_DOUBLE_EQ(layout.size.height, 3 + 40 + 3 + 26 + 26 + 3, 0);
    double width = 15 + text_width(@"Simple Playlist", 13) + 12 + text_width(@"View \u203A Layouts", 11) + 24 +
                   text_width(@"Ctrl+1", 11) + 15;
    ASSERT_DOUBLE_EQ(layout.size.width, fmax(width, 215), 0);
    ASSERT_TRUE(layout.rows[2].item == item);
    ASSERT_STR_EQ(layout.rows[2].title.UTF8String, "Simple Playlist");
    ASSERT_EQ([layout rowAfter:-1 down:YES], 2);
    ASSERT_EQ([layout rowAfter:2 down:YES], 2);

    /* the view is in the menu, from border to border, and stays there when the results change */
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout level:0];
    NSRect place = [field.superview convertRect:field.frame toView:view];
    ASSERT_TRUE(NSEqualRects(place, NSMakeRect(16 + 1, 8 + 3, layout.size.width - 2, 40)));
    NSView *around = field.superview;
    view.menuLayout = [[_CRModernMenuLayout alloc] initWithRows:@[ [_CRModernMenuRow rowWithView:field height:36] ]
                                                        options:kShadow];
    ASSERT_TRUE(field.superview == around && around.superview == view);
    ASSERT_DOUBLE_EQ(field.frame.size.height, 36, 0);
    /* half open: its upper part is cut off, and it isn't taken out */
    view.visibleHeight = view.menuLayout.size.height - 10;
    ASSERT_DOUBLE_EQ(around.frame.size.height, 26, 0.01);
    ASSERT_DOUBLE_EQ(field.frame.origin.y, -10, 0.01);
    view.menuLayout = simple_layout(2, 0, kShadow);
    ASSERT_TRUE(around.superview == nil);
}

static void test_visibility_of_the_image(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *item = add(menu, @"Icon", @"", 0);
    double without = layout_of(menu, kShadow).titleX;
    item.image = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
    ASSERT_EQ(item.preferredImageVisibility, NSMenuItemImageVisibilityAutomatic);
    double with = layout_of(menu, kShadow).titleX;
    ASSERT_TRUE(with > without);
    item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
    ASSERT_DOUBLE_EQ(layout_of(menu, kShadow).titleX, with, 0);
    item.preferredImageVisibility = NSMenuItemImageVisibilityHidden;
    ASSERT_DOUBLE_EQ(layout_of(menu, kShadow).titleX, without, 0);
    ASSERT_TRUE(layout_of(menu, kShadow).rows[0].image == nil);
    ASSERT_EQ(((NSMenuItem *)[item copy]).preferredImageVisibility, NSMenuItemImageVisibilityHidden);
}

/* The view of an item: nothing else of the item is in the menu */
static void test_view_of_an_item(void) {
    [NSApplication sharedApplication];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"M"];
    menu.autoenablesItems = NO;
    add(menu, @"One", @"", 0);
    NSMenuItem *item = add(menu, @"A title which would make the menu a lot wider than it is without this one", @"e", CTRL);
    item.state = NSControlStateValueOn;
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(5, 7, 300, 50)];
    NSView *inner = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [view addSubview:inner];
    ASSERT_TRUE(inner.enclosingMenuItem == nil);
    item.view = view;
    ASSERT_TRUE(view.enclosingMenuItem == item && inner.enclosingMenuItem == item);
    ASSERT_TRUE(((NSMenuItem *)[item copy]).view == nil);
    ASSERT_TRUE(!item.highlighted);
    [menu cancelTracking]; /* (it is not open) */

    _CRModernMenuLayout *layout = layout_of(menu, kShadow);
    ASSERT_DOUBLE_EQ(layout.size.width, 302, 0);
    ASSERT_DOUBLE_EQ(layout.size.height, 3 + 26 + 50 + 3, 0);
    ASSERT_DOUBLE_EQ(layout.titleX, layout.checkX, 0);
    ASSERT_TRUE(layout.rows[1].hasItemView && layout.rows[1].selectable && !layout.rows[0].hasItemView);

    /* one which is narrower than the menu stays so, or goes where its mask says */
    view.frame = NSMakeRect(0, 0, 40, 20);
    item.view = nil;
    item.view = view;
    ASSERT_TRUE(NSEqualRects(layout_of(menu, kShadow).rows[1].viewFrame, NSMakeRect(0, 0, 40, 20)));
    view.autoresizingMask = NSViewMinXMargin;
    double small = layout_of(menu, kShadow).rows[1].frame.size.width;
    ASSERT_DOUBLE_EQ(small, 215 - 2, 0);
    ASSERT_TRUE(NSEqualRects(layout_of(menu, kShadow).rows[1].viewFrame, NSMakeRect(small - 40, 0, 40, 20)));
    view.autoresizingMask = NSViewWidthSizable;
    _CRModernMenuView *shown = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(menu, kShadow) level:0];
    ASSERT_DOUBLE_EQ(view.frame.size.width, small, 0);
    ASSERT_DOUBLE_EQ(view.frame.size.height, 20, 0);
    ASSERT_TRUE(NSEqualRects([view.superview convertRect:view.frame toView:shown], [shown rectOfRow:1]));
    ASSERT_DOUBLE_EQ(layout_of(menu, kShadow).rows[1].frame.size.width, small, 0); /* it does not grow each time */
    [shown giveViewsBack];
    ASSERT_TRUE(view.superview == nil);

    item.view = nil;
    ASSERT_TRUE(view.enclosingMenuItem == nil);
    ASSERT_STR_EQ(layout_of(menu, kShadow).rows[1].title.UTF8String, item.title.UTF8String);
}

/* --- Points and keys --- */

static void test_row_at_a_point(void) {
    _CRModernMenuLayout *layout = layout_of(file_menu(), kShadow);
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(100, 3) scrollOffset:0], 0);
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(1, 28.9) scrollOffset:0], 0); /* also beside the highlight */
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(100, 29) scrollOffset:0], 1);
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(100, 212) scrollOffset:0], -1); /* a separator */
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(100, 214) scrollOffset:0], 9);
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(100, 346) scrollOffset:0], 14);
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(100, 347) scrollOffset:0], -1);
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(100, 2) scrollOffset:0], -1);
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(0, 20) scrollOffset:0], -1);
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(layout.size.width - 1, 20) scrollOffset:0], -1);

    /* a disabled row is a row; in the view the shadow is around the menu */
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:simple_layout(3, 2, kShadow) level:0];
    ASSERT_EQ([view rowAtPoint:NSMakePoint(16 + 50, 8 + 3 + 26)], 1);
    ASSERT_EQ([view rowAtPoint:NSMakePoint(16 + 50, 8 + 2)], -1);
    ASSERT_EQ([view rowAtPoint:NSMakePoint(10, 8 + 20)], -1);
}

static void test_next_and_previous_row(void) {
    /* separators are skipped, and it goes around the ends */
    _CRModernMenuLayout *file = layout_of(file_menu(), kShadow);
    ASSERT_EQ([file rowAfter:-1 down:YES], 0);
    ASSERT_EQ([file rowAfter:-1 down:NO], 14);
    ASSERT_EQ([file rowAfter:7 down:YES], 9);
    ASSERT_EQ([file rowAfter:9 down:NO], 7);
    ASSERT_EQ([file rowAfter:14 down:YES], 0);
    ASSERT_EQ([file rowAfter:0 down:NO], 14);
    /* WinUI (MenuFlyoutPresenter::CycleFocus) takes only what can have the focus: disabled rows are skipped */
    _CRModernMenuLayout *some = simple_layout(5, 1 | 4 | 16, kShadow);
    ASSERT_EQ([some rowAfter:-1 down:YES], 1);
    ASSERT_EQ([some rowAfter:1 down:YES], 3);
    ASSERT_EQ([some rowAfter:3 down:YES], 1);
    ASSERT_EQ([some rowAfter:1 down:NO], 3);
    ASSERT_EQ([some rowAfter:-1 down:NO], 3);
    ASSERT_EQ([some rowAfter:2 down:YES], 3); /* from a row where the pointer was */
    ASSERT_EQ([simple_layout(3, 7, kShadow) rowAfter:-1 down:YES], -1);
    ASSERT_EQ([simple_layout(0, 0, kShadow) rowAfter:-1 down:YES], -1);
}

/* --- Scrolling --- */

static void test_a_menu_higher_than_the_room_scrolls(void) {
    _CRModernMenuOptions options = kShadow;
    options.maximumHeight = 206; /* 200 of the 20 * 26 */
    _CRModernMenuLayout *layout = simple_layout(20, 0, options);
    ASSERT_DOUBLE_EQ(layout.size.height, 206, 0);
    ASSERT_DOUBLE_EQ(layout.maximumScrollOffset, 320, 0);
    ASSERT_TRUE(NSEqualRects(layout.visibleRowsRect, NSMakeRect(1, 3, layout.size.width - 2, 200)));
    ASSERT_DOUBLE_EQ([layout clampedScrollOffset:-5], 0, 0);
    ASSERT_DOUBLE_EQ([layout clampedScrollOffset:1000], 320, 0);
    /* WinUI: a notch of the wheel is 48 points, or 15 % of the visible height */
    ASSERT_DOUBLE_EQ([layout scrollOffset:0 byNotches:1], 48, 0);
    ASSERT_DOUBLE_EQ([layout scrollOffset:100 byNotches:-0.5], 76, 0);
    ASSERT_DOUBLE_EQ([layout scrollOffset:310 byNotches:1], 320, 0);
    options.maximumHeight = 406;
    ASSERT_DOUBLE_EQ([simple_layout(20, 0, options) scrollOffset:0 byNotches:1], 60, 0);
    /* a number of rows */
    ASSERT_DOUBLE_EQ([layout heightWithRows:5], 5 * 26 + 6, 0);
    ASSERT_DOUBLE_EQ([layout heightWithRows:100], 20 * 26 + 6, 0);
    ASSERT_DOUBLE_EQ([layout heightWithRows:0], 0, 0);

    /* only as far as needed */
    ASSERT_DOUBLE_EQ([layout scrollOffset:0 toShowRow:6], 0, 0);
    ASSERT_DOUBLE_EQ([layout scrollOffset:0 toShowRow:7], 8 * 26 - 200, 0);
    ASSERT_DOUBLE_EQ([layout scrollOffset:100 toShowRow:2], 52, 0);
    ASSERT_DOUBLE_EQ([layout scrollOffset:100 toShowRow:19], 320, 0);
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(50, 3) scrollOffset:52], 2);
    ASSERT_EQ([layout rowAtPoint:NSMakePoint(50, 204) scrollOffset:52], -1);

    /* the mark: 2 wide, 2 from the edge, at least 32 high, at both ends */
    NSRect bar = [layout scrollBarAtOffset:0];
    ASSERT_DOUBLE_EQ(NSMaxX(bar), layout.size.width - 3, 0);
    ASSERT_DOUBLE_EQ(bar.size.width, 2, 0);
    ASSERT_DOUBLE_EQ(bar.size.height, 200.0 * 200 / 520, 0.01);
    ASSERT_DOUBLE_EQ(NSMinY(bar), 3, 0.01);
    ASSERT_DOUBLE_EQ(NSMaxY([layout scrollBarAtOffset:320]), 203, 0.01);
    ASSERT_DOUBLE_EQ([simple_layout(200, 0, options) scrollBarAtOffset:0].size.height, 32, 0);

    /* with room for everything there is nothing to scroll */
    options.maximumHeight = 5000;
    layout = simple_layout(20, 0, options);
    ASSERT_DOUBLE_EQ(layout.size.height, 526, 0);
    ASSERT_DOUBLE_EQ(layout.maximumScrollOffset, 0, 0);
    ASSERT_TRUE(NSIsEmptyRect([layout scrollBarAtOffset:0]));
}

static void test_the_first_row_shows_what_is_above_it(void) {
    _CRModernMenuOptions options = kShadow;
    options.maximumHeight = 106;
    /* the first two and the last are disabled: the keyboard doesn't stop there */
    _CRModernMenuLayout *layout = simple_layout(10, 3 | 512, options);
    ASSERT_DOUBLE_EQ([layout scrollOffset:200 toShowRow:2], 0, 0);
    ASSERT_DOUBLE_EQ([layout scrollOffset:0 toShowRow:8], 10 * 26 - 100, 0);
}

/* --- The bar --- */

static void test_items_of_the_bar(void) {
    [NSApplication sharedApplication];
    _CRModernMenuBarLayout *bar = [[_CRModernMenuBarLayout alloc] initWithMenu:main_menu() width:600 askDelegate:YES];
    ASSERT_EQ(bar.items.count, 3);
    ASSERT_DOUBLE_EQ(bar.size.height, 28, 0);
    ASSERT_DOUBLE_EQ(bar.size.width, 600, 0);
    /* 4 are free before the first item, and nothing between two */
    double x = 4;
    for (_CRModernMenuBarItem *item in bar.items) {
        ASSERT_TRUE(NSEqualRects(item.frame, NSMakeRect(x, 0, text_width(item.title, 13) + 20, 28)));
        x = NSMaxX(item.frame);
    }
    double end = NSMaxX(bar.items[0].frame);
    ASSERT_EQ([bar itemAtPoint:NSMakePoint(end - 0.5, 10)], 0);
    ASSERT_EQ([bar itemAtPoint:NSMakePoint(end, 10)], 1);
    ASSERT_STR_EQ(bar.items[1].title.UTF8String, "Edit");
    ASSERT_EQ([bar itemAtPoint:NSMakePoint(5, 0)], 0);
    /* what is free belongs to no item */
    ASSERT_EQ([bar itemAtPoint:NSMakePoint(3, 10)], -1);
    ASSERT_EQ([bar itemAtPoint:NSMakePoint(NSMinX(bar.items[2].frame), 27)], 2);
    ASSERT_EQ([bar itemAtPoint:NSMakePoint(x + 1, 10)], -1);
    ASSERT_EQ([bar itemAfter:-1 right:YES], 0);
    ASSERT_EQ([bar itemAfter:2 right:YES], 0);
    ASSERT_EQ([bar itemAfter:0 right:NO], 2);
    ASSERT_EQ([bar overflowRows].count, 0);
}

static void test_items_which_do_not_fit_are_in_a_menu(void) {
    [NSApplication sharedApplication];
    NSMenu *menu = main_menu();
    _CRModernMenuBarLayout *all = [[_CRModernMenuBarLayout alloc] initWithMenu:menu width:0 askDelegate:YES];
    double needed = all.size.width;
    ASSERT_DOUBLE_EQ(needed, NSMaxX(all.items[2].frame) + 4, 0);
    ASSERT_EQ([all layoutWithWidth:needed].items.count, 3);
    _CRModernMenuBarLayout *bar = [all layoutWithWidth:needed - 1];
    _CRModernMenuBarItem *more = bar.items.lastObject;
    ASSERT_TRUE(more.item == nil && more.enabled);
    ASSERT_TRUE(NSMaxX(more.frame) <= needed - 1 - 4);
    NSArray<_CRModernMenuRow *> *rows = [bar overflowRows];
    ASSERT_EQ(bar.items.count - 1 + rows.count, 3);
    ASSERT_TRUE(rows.lastObject.item == [menu itemAtIndex:2] && rows.lastObject.hasSubmenu);
    /* no room for anything: all of them are there */
    bar = [all layoutWithWidth:10];
    ASSERT_EQ(bar.items.count, 1);
    ASSERT_EQ([bar overflowRows].count, 3);
}

/* --- The animation --- */

static void test_the_curve(void) {
    /* how far the content of a menu which is 440 high still has to go */
    static const int table[][2] = { { 0, 220 }, { 10, 160 }, { 20, 133 }, { 40, 96 }, { 60, 71 }, { 80, 52 }, { 100, 38 },
                                    { 150, 14 }, { 200, 3 }, { 250, 0 } };
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        ASSERT_DOUBLE_EQ(_CRModernMenuOpeningDistance(440, NO, table[i][0]), table[i][1], 0.55);
        ASSERT_DOUBLE_EQ(_CRModernMenuOpeningHeight(440, NO, table[i][0]), 440 - table[i][1], 0.55);
    }
    ASSERT_DOUBLE_EQ(_CRModernMenuCurve(-1), 0, 0);
    ASSERT_DOUBLE_EQ(_CRModernMenuCurve(2), 1, 0);
    /* a submenu misses 0.67 at the start */
    ASSERT_DOUBLE_EQ(_CRModernMenuOpeningHeight(100, YES, 0), 33, 0.01);
    ASSERT_DOUBLE_EQ(_CRModernMenuOpeningHeight(100, YES, 400), 100, 0);
    ASSERT_DOUBLE_EQ(_CRModernMenuClosingOpacity(0), 1, 0);
    ASSERT_DOUBLE_EQ(_CRModernMenuClosingOpacity(41.5), 0.5, 0.001);
    ASSERT_DOUBLE_EQ(_CRModernMenuClosingOpacity(83), 0, 0);
    ASSERT_DOUBLE_EQ(_CRModernMenuClosingOpacity(500), 0, 0);
}

static void test_room_for_the_shadow(void) {
    /* WinUI: e = 16 reaches out by 16, 8 lower */
    NSEdgeInsets menu = _CRModernMenuInsets(_CRModernMenuStyleShadow, 0);
    ASSERT_TRUE(menu.left == 16 && menu.right == 16 && menu.top == 8 && menu.bottom == 24);
    NSEdgeInsets submenu = _CRModernMenuInsets(_CRModernMenuStyleShadow, 1);
    ASSERT_TRUE(submenu.left == 20 && submenu.right == 20 && submenu.top == 10 && submenu.bottom == 30);
    NSEdgeInsets plain = _CRModernMenuInsets(_CRModernMenuStylePlain, 1);
    ASSERT_TRUE(plain.left == 0 && plain.right == 0 && plain.top == 0 && plain.bottom == 0);
}

/* --- Pixels --- */

/* What a view draws, in pixels of 0xAARRGGBB with premultiplied alpha, the first row at the top */
typedef struct {
    int width, height;
    double scale;
    uint32_t *pixels;
} Shot;

@protocol CRDrawsInRect
- (void)drawRect:(NSRect)rect;
@end

static void draw_into(Shot shot, NSView *view, NSPoint at, NSRect dirty) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(shot.pixels, (size_t)shot.width, (size_t)shot.height, 8, (size_t)shot.width * 4, space,
                                           (uint32_t)kCGBitmapByteOrder32Little | (uint32_t)kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    CGContextTranslateCTM(c, 0, shot.height);
    CGContextScaleCTM(c, shot.scale, -shot.scale);
    CGContextTranslateCTM(c, at.x, at.y);
    _crb_set_flipped(c, YES);
    _CRGraphicsContextPush(c, view.frame.size.height, YES);
    [view drawRect:dirty];
    _CRGraphicsContextPop();
    CGContextRelease(c);
}

static Shot new_shot(double width, double height, double scale) {
    Shot shot = { (int)ceil(width * scale), (int)ceil(height * scale), scale, NULL };
    shot.pixels = calloc((size_t)shot.width * (size_t)shot.height, 4);
    return shot;
}

static Shot shot_of(NSView *view, double scale) {
    Shot shot = new_shot(view.frame.size.width, view.frame.size.height, scale);
    draw_into(shot, view, NSZeroPoint, view.bounds);
    return shot;
}

static uint32_t pixel(Shot shot, int x, int y) {
    if (x < 0 || y < 0 || x >= shot.width || y >= shot.height) return 0;
    return shot.pixels[(size_t)y * (size_t)shot.width + (size_t)x];
}

/* The pixel at a point of the menu in the view (from its top left corner; the pixel to the right of and below the point) */
static uint32_t menu_pixel(Shot shot, _CRModernMenuView *view, double x, double y) {
    return pixel(shot, (int)floor((view.menuRect.origin.x + x) * shot.scale + 1e-6),
                 (int)floor((view.menuRect.origin.y + y) * shot.scale + 1e-6));
}

/* It on a window of this colour */
static uint32_t over(uint32_t p, uint32_t background) {
    uint32_t out = 0xFF000000u, rest = 255 - (p >> 24);
    for (int shift = 0; shift < 24; shift += 8) {
        uint32_t v = ((p >> shift) & 255) + (((background >> shift) & 255) * rest + 127) / 255;
        out |= (v > 255 ? 255 : v) << shift;
    }
    return out;
}

static int distance(uint32_t a, uint32_t b) {
    int most = 0;
    for (int shift = 0; shift < 32; shift += 8) {
        int d = abs((int)((a >> shift) & 255) - (int)((b >> shift) & 255));
        if (d > most) most = d;
    }
    return most;
}

#define ASSERT_PIXEL(actual, expected, tolerance) do { \
    uint32_t _p = (actual); \
    if (distance(_p, (expected)) > (tolerance)) { \
        fprintf(stderr, "  FAIL %s:%d: %s is %08x, expected %08x\n", __FILE__, __LINE__, #actual, (unsigned)_p, \
                (unsigned)(expected)); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

/* The largest distance from the background in a part of the menu: how strong its text is */
static int ink(Shot shot, _CRModernMenuView *view, NSRect part, uint32_t background) {
    int most = 0;
    for (double y = NSMinY(part); y < NSMaxY(part); y += 1 / shot.scale) {
        for (double x = NSMinX(part); x < NSMaxX(part); x += 1 / shot.scale) {
            int d = distance(menu_pixel(shot, view, x, y), background);
            if (d > most) most = d;
        }
    }
    return most;
}

static const struct {
    uint32_t window, background, separator, below, ink, disabledInk;
} kLook[2] = {
    /* (the ink: how far the colour of the text is from the background) */
    { 0xFFF9F9F9, 0xFFF9F9F9, 0xFFEAEAEA, 0xFFDBDBDB, 0xF9 * 0xE4 / 255, 0xF9 * 0x5C / 255 },
    { 0xFF272727, 0xFF2C2C2C, 0xFF3D3D3D, 0xFF1E1E1E, 0xFF - 0x2C, (0xFF - 0x2C) * 0x5D / 255 },
};

static uint32_t argb_of(NSColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [color getRed:&r green:&g blue:&b alpha:&a];
    return (uint32_t)lround(a * 255) << 24 | (uint32_t)lround(r * 255) << 16 | (uint32_t)lround(g * 255) << 8 |
           (uint32_t)lround(b * 255);
}

/* The chosen row looks as a selected one of a table */
static uint32_t chosen_colour(void) { return argb_of([NSColor selectedContentBackgroundColor]); }
static uint32_t chosen_text_colour(void) { return argb_of([NSColor alternateSelectedControlTextColor]); }

static void check_look(BOOL dark, double scale) {
    NSMenu *menu = file_menu();
    [menu itemAtIndex:5].enabled = NO;
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(menu, kShadow) level:0];
    view.dark = dark;
    view.highlightedRow = 1;
    Shot shot = shot_of(view, scale);
    double w = view.menuLayout.size.width;
    uint32_t window = kLook[dark].window, background = kLook[dark].background, chosen = chosen_colour();

    /* outside: nothing at the edge of the view, only shadow in the rounded corner, and below the menu as in the picture */
    ASSERT_EQ(pixel(shot, 0, 0), 0);
    ASSERT_EQ(pixel(shot, shot.width - 1, 0), 0);
    ASSERT_TRUE((menu_pixel(shot, view, 0, 0) >> 24) < 0x40);
    ASSERT_TRUE((menu_pixel(shot, view, w - 1, 349) >> 24) < 0x60);
    ASSERT_PIXEL(over(menu_pixel(shot, view, w / 2, 350), window), kLook[dark].below, 5);
    ASSERT_PIXEL(over(menu_pixel(shot, view, w / 2, 350 + 18), window), window, 2);
    /* the shadow is the same all along the menu, though it's put together */
    for (int y = 60; y < 290; y++) ASSERT_PIXEL(menu_pixel(shot, view, -2, y), menu_pixel(shot, view, -2, 60), 1);

    /* the border is darker than the background, and one point wide */
    uint32_t border = over(menu_pixel(shot, view, 0, 200), window);
    ASSERT_TRUE((border & 255) < (background & 255) - 8);
    ASSERT_PIXEL(menu_pixel(shot, view, 1, 200), background, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, w - 1 - 1 / scale, 200), background, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 1), background, 0);

    /* the highlight: from 31 to 53, from 5 to 5 before the end, its corners round */
    ASSERT_PIXEL(menu_pixel(shot, view, 8, 38), chosen, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 5, 42), chosen, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 4.99, 42), background, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, w - 5 - 1 / scale, 42), chosen, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, w - 5, 42), background, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 31), chosen, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 30.99), background, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 11, 52), chosen, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 11, 53), background, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 5, 31), background, 3);

    /* the separator, from border to border */
    ASSERT_PIXEL(menu_pixel(shot, view, 1, 212), kLook[dark].separator, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, w - 1 - 1 / scale, 212), kLook[dark].separator, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 211.99), background, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 213), background, 0);

    /* the text of an enabled row ("Open") has its full strength somewhere, that of a disabled one ("Save") is weaker, that of
       the chosen one ("New window") and its shortcut have the colour for it */
    int enabled = ink(shot, view, NSMakeRect(15, 84, 30, 20), background);
    int disabled = ink(shot, view, NSMakeRect(15, 136, 30, 20), background);
    ASSERT_TRUE(enabled > (int)kLook[dark].ink * 3 / 4 && enabled <= (int)kLook[dark].ink + 4);
    ASSERT_TRUE(disabled > (int)kLook[dark].disabledInk / 2 && disabled <= (int)kLook[dark].disabledInk + 4);
    const NSRect texts[] = { { { 15, 32 }, { 30, 20 } }, { { w - 45, 32 }, { 30, 20 } } };
    int full = distance(chosen_text_colour(), chosen);
    for (int i = 0; i < 2; i++) {
        int strength = ink(shot, view, texts[i], chosen);
        ASSERT_TRUE(strength > full * 2 / 3 && strength <= full + 4);
    }
    /* the arrow of "Recent" ends 15 before the edge */
    ASSERT_TRUE(ink(shot, view, NSMakeRect(w - 27, 110, 12, 20), background) > 60);
    ASSERT_EQ(ink(shot, view, NSMakeRect(w - 15, 110, 14, 20), background), 0);
    free(shot.pixels);
}

static void test_pixels_light(void) { check_look(NO, 1); }
static void test_pixels_light_twice_as_large(void) { check_look(NO, 2); }
static void test_pixels_dark(void) { check_look(YES, 1); }
static void test_pixels_dark_twice_as_large(void) { check_look(YES, 2); }

/* At a scale of 1.5 the lines are two whole pixels */
static void test_lines_are_sharp_between_the_scales(void) {
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(file_menu(), kShadow) level:0];
    view.highlightedRow = 1;
    Shot shot = shot_of(view, 1.5);
    int x = (int)((16 + 120) * 1.5), lines = 0;
    for (int y = (int)((8 + 209) * 1.5); y < (int)((8 + 217) * 1.5); y++) {
        uint32_t p = pixel(shot, x, y);
        if (p == 0xFFF9F9F9) continue;
        ASSERT_PIXEL(p, kLook[0].separator, 1);
        lines++;
    }
    ASSERT_EQ(lines, 2);
    /* the edges of the highlight: no pixel between its colour and the background */
    x = (int)((16 + 11) * 1.5);
    for (int y = (int)((8 + 29) * 1.5); y < (int)((8 + 55) * 1.5); y++) {
        uint32_t p = pixel(shot, x, y);
        ASSERT_TRUE(distance(p, 0xFFF9F9F9) == 0 || distance(p, chosen_colour()) <= 1);
    }
    free(shot.pixels);
}

static double luminance(uint32_t p) {
    double sum = 0;
    const double weight[3] = { 0.0722, 0.7152, 0.2126 };
    for (int i = 0; i < 3; i++) {
        double v = ((p >> (8 * i)) & 255) / 255.0;
        sum += weight[i] * (v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4));
    }
    return sum;
}

static double contrast(uint32_t a, uint32_t b) {
    double x = luminance(a) + 0.05, y = luminance(b) + 0.05;
    return x > y ? x / y : y / x;
}

/* The style for a system without transparent windows: nothing outside of the menu, nothing which shines through */
static void test_the_plain_style_is_opaque(void) {
    static const double scales[] = { 1, 1.5, 2 };
    for (int dark = 0; dark < 2; dark++) {
        for (size_t s = 0; s < 3; s++) {
            _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(file_menu(), kPlain) level:1];
            ASSERT_TRUE(NSEqualSizes(view.frame.size, view.menuLayout.size));
            ASSERT_TRUE(NSEqualPoints(view.menuRect.origin, NSZeroPoint));
            view.dark = dark != 0;
            view.highlightedRow = 0;
            view.focusedRow = 14;
            view.accessKeys = @[ @"N", @"W" ];
            for (int opening = 0; opening < 2; opening++) {
                view.visibleHeight = opening ? 250 : 0;
                Shot shot = shot_of(view, scales[s]);
                int translucent = 0;
                for (int i = 0; i < shot.width * shot.height; i++) translucent += (shot.pixels[i] >> 24) != 255;
                ASSERT_EQ(translucent, 0);
                /* square corners in the colour of the border, which shows against both kinds of windows */
                uint32_t border = pixel(shot, shot.width / 2, 0);
                ASSERT_TRUE(contrast(border, 0xFFF9F9F9) >= 3 && contrast(border, 0xFF272727) >= 3);
                ASSERT_PIXEL(pixel(shot, 0, 0), border, 0);
                ASSERT_PIXEL(pixel(shot, shot.width - 1, 0), border, 0);
                ASSERT_PIXEL(pixel(shot, 0, shot.height - 1), border, 0);
                ASSERT_PIXEL(pixel(shot, shot.width - 1, shot.height - 1), border, 0);
                ASSERT_PIXEL(pixel(shot, 0, shot.height / 2), border, 0);
                ASSERT_PIXEL(pixel(shot, 2, 2), kLook[dark].background, 0);
                free(shot.pixels);
            }
        }
    }
}

/* The view which writes down what it is told to draw again */
@interface CRInvalidatedMenuView : _CRModernMenuView
@property (nonatomic) BOOL all;
@property (nonatomic, strong) NSMutableArray<NSValue *> *rects;
@end
@implementation CRInvalidatedMenuView
- (void)setNeedsDisplay:(BOOL)flag { if (flag) self.all = YES; }
- (void)setNeedsDisplayInRect:(NSRect)rect { [self.rects addObject:[NSValue valueWithRect:rect]]; }
@end

static void test_a_moving_highlight_draws_two_rows(void) {
    static const double scales[] = { 1, 1.5, 2 };
    for (size_t s = 0; s < 3; s++) {
        CRInvalidatedMenuView *view = [[CRInvalidatedMenuView alloc] initWithMenuLayout:layout_of(file_menu(), kShadow) level:0];
        view.highlightedRow = 0;
        Shot shot = shot_of(view, scales[s]);
        view.all = NO;
        view.rects = [NSMutableArray array];
        view.highlightedRow = 1;
        ASSERT_TRUE(!view.all);
        ASSERT_EQ(view.rects.count, 2);
        for (NSValue *value in view.rects) {
            ASSERT_TRUE(value.rectValue.size.height <= 26);
            draw_into(shot, view, NSZeroPoint, value.rectValue);
        }
        Shot whole = shot_of(view, scales[s]);
        int different = 0;
        for (int i = 0; i < shot.width * shot.height; i++) different += distance(shot.pixels[i], whole.pixels[i]) > 0;
        ASSERT_EQ(different, 0);
        free(shot.pixels);
        free(whole.pixels);
        view.highlightedRow = 1;
        ASSERT_EQ(view.rects.count, 2); /* nothing changed */
    }
}

static void test_open_focused_and_disabled_rows(void) {
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(view_menu(), kShadow) level:0];
    view.openRow = 0;
    view.highlightedRow = 3; /* disabled: no highlight */
    Shot shot = shot_of(view, 1);
    uint32_t chosen = chosen_colour();
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 6), chosen, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 10, 94), 0xFFF9F9F9, 0);
    free(shot.pixels);
    view.focusedRow = 1;
    shot = shot_of(view, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 10, 94), 0xFFF9F9F9, 0);
    /* the second row (29 to 55), chosen by the keyboard: the same highlight, and no frame around it */
    double w = view.menuLayout.size.width;
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 29), 0xFFF9F9F9, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 30), 0xFFF9F9F9, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 31), chosen, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 52), chosen, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 53), 0xFFF9F9F9, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 1, 42), 0xFFF9F9F9, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, w - 2, 42), 0xFFF9F9F9, 0);
    /* the check mark, in the weaker colour, and in that of the text with the pointer */
    int weak = ink(shot, view, NSMakeRect(15, 58, 12, 20), 0xFFF9F9F9);
    ASSERT_TRUE(weak > 60 && weak < 0x9E);
    free(shot.pixels);
    view.highlightedRow = 2;
    shot = shot_of(view, 1);
    ASSERT_TRUE(ink(shot, view, NSMakeRect(15, 58, 12, 20), chosen) > distance(chosen_text_colour(), chosen) / 2);
    free(shot.pixels);
}

/* The pointer or the keyboard went on to another row, and the submenu is still open for a moment: only that row is lit. The one
   with the submenu is lit again when nothing else in its menu is. What is drawn again is enough for that. */
static void test_the_row_of_an_open_submenu_is_not_lit_beside_another(void) {
    uint32_t chosen = chosen_colour();
    for (int keyboard = 0; keyboard < 2; keyboard++) {
        CRInvalidatedMenuView *view = [[CRInvalidatedMenuView alloc] initWithMenuLayout:layout_of(view_menu(), kShadow) level:0];
        NSString *key = keyboard ? @"focusedRow" : @"highlightedRow";
        view.openRow = 0;
        Shot shot = shot_of(view, 1);
        static const int rows[] = { 1, -1, 1, 0, 2, 3 /* (disabled) */ };
        for (size_t i = 0; i < sizeof(rows) / sizeof(rows[0]); i++) {
            view.rects = [NSMutableArray array];
            [view setValue:@(rows[i]) forKey:key];
            for (NSValue *value in view.rects) draw_into(shot, view, NSZeroPoint, value.rectValue);
            BOOL other = rows[i] == 1 || rows[i] == 2;
            ASSERT_PIXEL(menu_pixel(shot, view, 100, 6), other ? 0xFFF9F9F9 : chosen, 1);
            ASSERT_PIXEL(menu_pixel(shot, view, 100, 31), rows[i] == 1 ? chosen : 0xFFF9F9F9, 1);
        }
        free(shot.pixels);
    }
}

static void test_the_keyboard_and_the_pointer_choose_alike(void) {
    for (int dark = 0; dark < 2; dark++) {
        for (NSInteger row = 0; row < 3; row++) { /* one with a submenu, two with a check mark */
            _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(view_menu(), kShadow) level:0];
            view.dark = dark != 0;
            Shot none = shot_of(view, 1);
            view.highlightedRow = row;
            Shot pointer = shot_of(view, 1);
            view.highlightedRow = -1;
            view.focusedRow = row;
            Shot keyboard = shot_of(view, 1);
            size_t size = (size_t)none.width * (size_t)none.height * 4;
            ASSERT_TRUE(memcmp(pointer.pixels, keyboard.pixels, size) == 0);
            ASSERT_TRUE(memcmp(pointer.pixels, none.pixels, size) != 0);
            free(none.pixels);
            free(pointer.pixels);
            free(keyboard.pixels);
        }
    }
}

/* However it is lit, and only this one */
static void test_an_inactive_row_has_the_colours_of_an_inactive_selection(void) {
    [NSApplication sharedApplication];
    const uint32_t fill = argb_of([NSColor unemphasizedSelectedContentBackgroundColor]);
    const uint32_t text = argb_of([NSColor unemphasizedSelectedTextColor]);
    ASSERT_TRUE(fill != chosen_colour());
    ASSERT_TRUE(contrast(text, fill) >= 4.5);
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(file_menu(), kShadow) level:0];
    view.inactiveRow = 1;
    Shot shot = shot_of(view, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 8, 42), 0xFFF9F9F9, 0); /* not lit at all */
    free(shot.pixels);
    for (int how = 0; how < 3; how++) {
        view.highlightedRow = how == 0 ? 1 : 0;
        view.openRow = how == 1 ? 1 : -1;
        view.focusedRow = how == 2 ? 1 : -1;
        shot = shot_of(view, 1);
        ASSERT_PIXEL(menu_pixel(shot, view, 8, 42), fill, 1);
        if (how) ASSERT_PIXEL(menu_pixel(shot, view, 8, 16), chosen_colour(), 1);
        free(shot.pixels);
    }
}

/* The chosen one is not in the accent colour, on which its text could not be read */
static void test_a_disabled_result_is_chosen_in_grey(void) {
    [NSApplication sharedApplication];
    NSArray *rows = @[ [_CRModernMenuRow rowWithResult:@"HHHH" titleStart:0 boldRanges:@[] shortcut:nil opensSubmenu:NO enabled:NO] ];
    _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc] initWithRows:rows options:kShadow];
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout level:0];
    for (int focused = 0; focused < 2; focused++) {
        view.highlightedRow = focused ? -1 : 0;
        view.focusedRow = focused ? 0 : -1;
        Shot shot = shot_of(view, 1);
        ASSERT_PIXEL(menu_pixel(shot, view, 100, 16), 0xFFF0F0F0, 1);
        free(shot.pixels);
    }
}

static void test_access_keys_are_left_of_the_rows(void) {
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(file_menu(), kShadow) level:0];
    view.accessKeys = @[ @"N", @"W", @"" ];
    Shot shot = shot_of(view, 1);
    /* the label of the second row (29 to 55) ends 4 inside of the menu, and is 20 high */
    ASSERT_PIXEL(menu_pixel(shot, view, 3, 45), 0xFF767676, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 4, 45), 0xFFF9F9F9, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 2, 31), 0xFFF9F9F9, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 2, 32), 0xFF767676, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 2, 51), 0xFF767676, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 2, 52), 0xFFF9F9F9, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 2, 68), 0xFFF9F9F9, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, -8, 34), 0xFF767676, 0);
    free(shot.pixels);
}

/* Half open: the lower rows are at the top, the border and the shadow are those of a menu of this height */
static void test_a_menu_which_opens(void) {
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(file_menu(), kShadow) level:0];
    Shot open = shot_of(view, 1);
    view.visibleHeight = 175; /* of 350 */
    Shot half = shot_of(view, 1);
    double w = view.menuLayout.size.width;
    int ink_of_row = 0, different = 0;
    for (int y = 175 - 34; y < 175 - 9; y++) {
        for (int x = 1; x < w - 1; x++) {
            uint32_t now = menu_pixel(half, view, x, y), then = menu_pixel(open, view, x, y + 175);
            different += distance(now, then) > 0;
            ink_of_row += distance(now, 0xFFF9F9F9) > 60;
        }
    }
    ASSERT_EQ(different, 0);
    ASSERT_TRUE(ink_of_row > 10); /* "Exit" */
    for (int y = -5; y < 24; y++) { /* the lower border and the shadow */
        ASSERT_PIXEL(menu_pixel(half, view, w / 2, 175 + y), menu_pixel(open, view, w / 2, 350 + y), 1);
    }
    ASSERT_EQ(menu_pixel(half, view, w / 2, 175 + 25), 0);
    ASSERT_EQ([view rowAtPoint:NSMakePoint(16 + 50, 8 + 165)], 14);

    /* upwards: the lower edge stands still, the content comes from below */
    view.opensUpwards = YES;
    Shot up = shot_of(view, 1);
    ASSERT_EQ(menu_pixel(up, view, w / 2, 175 - 20) >> 24, 0);
    ASSERT_PIXEL(menu_pixel(up, view, w / 2, 349), menu_pixel(open, view, w / 2, 349), 1);
    ASSERT_EQ([view rowAtPoint:NSMakePoint(16 + 50, 8 + 185)], 0);
    different = 0;
    for (int y = 10; y < 40; y++) {
        for (int x = 1; x < w - 1; x++) {
            different += distance(menu_pixel(up, view, x, 175 + y), menu_pixel(open, view, x, y)) > 0;
        }
    }
    ASSERT_EQ(different, 0);
    free(open.pixels);
    free(half.pixels);
    free(up.pixels);
}

static void test_a_scrolled_menu(void) {
    _CRModernMenuOptions options = kShadow;
    options.maximumHeight = 206;
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:simple_layout(20, 0, options) level:0];
    view.scrollOffset = 5000;
    ASSERT_DOUBLE_EQ(view.scrollOffset, 320, 0);
    view.highlightedRow = 12; /* 8 of its 26 are above the edge */
    Shot shot = shot_of(view, 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 2), 0xFFF9F9F9, 0); /* nothing in the padding */
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 3), chosen_colour(), 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 18), chosen_colour(), 1);
    ASSERT_PIXEL(menu_pixel(shot, view, 100, 19), 0xFFF9F9F9, 0);
    ASSERT_EQ([view rowAtPoint:NSMakePoint(16 + 50, 8 + 202)], 19);
    double w = view.menuLayout.size.width;
    ASSERT_TRUE(distance(menu_pixel(shot, view, w - 4, 190), 0xFFF9F9F9) > 60); /* the mark is at the end */
    ASSERT_PIXEL(menu_pixel(shot, view, w - 4, 100), 0xFFF9F9F9, 0);
    free(shot.pixels);
}

/* The texts stand on the same lines with every font, and shortcuts of all lengths end at the same place */
static void test_lines_and_ends_of_texts(void) {
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(file_menu(), kShadow) level:0];
    double end = view.menuLayout.trailingX;
    /* "Exit" in the row from 321: the middle of its line is at 333.5, the baseline 0.414 * 13 below it, at 339. "Ctrl+Shift+W" in
       the row from 295: 309.5 and 314. */
    Shot shot = shot_of(view, 1);
    ASSERT_TRUE(ink(shot, view, NSMakeRect(16, 338, 6, 1), 0xFFF9F9F9) > 100);
    ASSERT_TRUE(ink(shot, view, NSMakeRect(16, 339, 6, 1), 0xFFF9F9F9) < 60);
    ASSERT_TRUE(ink(shot, view, NSMakeRect(end - 12, 313, 12, 1), 0xFFF9F9F9) > 50);
    ASSERT_TRUE(ink(shot, view, NSMakeRect(end - 12, 314, 12, 1), 0xFFF9F9F9) < 40);
    free(shot.pixels);
    for (int scale = 1; scale <= 2; scale++) {
        shot = shot_of(view, scale);
        double ends[2];
        for (int i = 0; i < 2; i++) { /* "Ctrl+N", "Ctrl+Shift+N" */
            NSRect row = view.menuLayout.rows[(NSUInteger)i].frame;
            ends[i] = end + 2;
            while (ends[i] > end - 6 &&
                   ink(shot, view, NSMakeRect(ends[i] - 1.0 / scale, NSMinY(row) + 3, 1.0 / scale, 20), 0xFFF9F9F9) < 40) {
                ends[i] -= 1.0 / scale;
            }
        }
        ASSERT_DOUBLE_EQ(ends[0], ends[1], 1);
        ASSERT_DOUBLE_EQ(ends[1], end, 2);
        free(shot.pixels);
    }
}

/* A title without room is cut, without dots, and doesn't run into the shortcut */
static void test_long_titles_are_cut(void) {
    [NSApplication sharedApplication];
    _CRModernMenuOptions options = { _CRModernMenuStyleShadow, 100, 200, 0 };
    NSArray *rows = @[ [_CRModernMenuRow rowWithTitle:@"WWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWW" path:nil shortcut:@"F1" enabled:YES] ];
    _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc] initWithRows:rows options:options];
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout level:0];
    Shot shot = shot_of(view, 1);
    double end = [layout titleEndOfRow:0];
    ASSERT_TRUE(ink(shot, view, NSMakeRect(end - 14, 5, 14, 22), 0xFFF9F9F9) > 100);
    ASSERT_EQ(ink(shot, view, NSMakeRect(end, 5, 23, 22), 0xFFF9F9F9), 0);
    ASSERT_TRUE(ink(shot, view, NSMakeRect(end + 24, 5, layout.shortcutWidth, 22), 0xFFF9F9F9) > 60);
    free(shot.pixels);
}

static void test_template_icons_have_the_colour_of_the_text(void) {
    [NSApplication sharedApplication];
    NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor redColor] set];
        NSRectFill(rect);
        return YES;
    }];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    add(menu, @"", @"", 0).image = image;
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(menu, kShadow) level:0];
    Shot shot = shot_of(view, 2);
    ASSERT_PIXEL(menu_pixel(shot, view, 23, 15), 0xFFFF0000, 1); /* from 15 to 31 */
    ASSERT_PIXEL(menu_pixel(shot, view, 14, 15), 0xFFF9F9F9, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, 32, 15), 0xFFF9F9F9, 0);
    free(shot.pixels);
    image.template = YES;
    view.menuLayout = layout_of(menu, kShadow);
    view.dark = YES;
    shot = shot_of(view, 2);
    ASSERT_PIXEL(menu_pixel(shot, view, 23, 15), 0xFFFFFFFF, 1);
    free(shot.pixels);
}

/* An icon with colours of its own keeps them on every row, also on a disabled one; a template follows the text */
static void test_icons_on_highlighted_and_disabled_rows(void) {
    [NSApplication sharedApplication];
    for (int template = 0; template < 2; template++) {
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
        menu.autoenablesItems = NO;
        for (int i = 0; i < 2; i++) {
            NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
                [[NSColor redColor] set];
                NSRectFill(rect);
                return YES;
            }];
            image.template = template;
            NSMenuItem *item = add(menu, @"", @"", 0);
            item.image = image;
            item.enabled = i == 0;
        }
        _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(menu, kShadow) level:0];
        view.highlightedRow = 0;
        Shot shot = shot_of(view, 2);
        uint32_t lit = menu_pixel(shot, view, 23, 15), disabled = menu_pixel(shot, view, 23, 15 + 26);
        free(shot.pixels);
        if (template) {
            ASSERT_PIXEL(lit, chosen_text_colour(), 1);
            ASSERT_TRUE(((disabled >> 16) & 0xFF) > 0x60 && ((disabled >> 16) & 0xFF) < 0xE0);
            ASSERT_EQ((disabled >> 16) & 0xFF, disabled & 0xFF);
        } else {
            ASSERT_PIXEL(lit, 0xFFFF0000, 1);
            ASSERT_PIXEL(disabled, 0xFFFF0000, 1);
        }
    }
}

/* --- The size of the menu's font --- */

static NSMenu *context_menu(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    add(menu, @"Play", @"\r", 0);
    add(menu, @"HHH", @"r", CTRL).state = NSControlStateValueOn;
    add(menu, @"Icon", @"", 0).image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor redColor] set];
        NSRectFill(rect);
        return YES;
    }];
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:@"More"];
    add(submenu, @"Inside", @"", 0);
    add_submenu(menu, @"More", submenu);
    add(menu, @"Remove", @"", 0).enabled = NO;
    return menu;
}

static _CRModernMenuLayout *layout_in_size(NSMenu *menu, double size) {
    return [[_CRModernMenuLayout alloc] initWithRows:rows_of(menu) options:kShadow
                                                font:size > 0 ? [NSFont systemFontOfSize:size] : nil];
}

static void test_a_small_font(void) {
    ASSERT_DOUBLE_EQ([NSFont menuFontOfSize:0].pointSize, 13, 0); /* the default, which the sizes of the others are parts of */
    const double f = 11.0 / 13;
    _CRModernMenuLayout *file = layout_in_size(file_menu(), 11);
    ASSERT_DOUBLE_EQ(file.factor, f, 1e-9);
    /* 26 would be 22, which is less than the least height of a row, 24; the separators, the border and what is above the first
       row stay */
    double y = 3;
    for (NSUInteger i = 0; i < 15; i++) {
        ASSERT_DOUBLE_EQ(NSMinY(file.rows[i].frame), y, 0);
        double height = i == 8 || i == 11 ? 3 : 24;
        ASSERT_DOUBLE_EQ(file.rows[i].frame.size.height, height, 0);
        y += height;
    }
    ASSERT_DOUBLE_EQ(file.size.height, 13 * 24 + 2 * 3 + 6, 0);
    ASSERT_TRUE(NSEqualRects([file highlightOfRow:0], NSMakeRect(5, 5, file.size.width - 10, 20)));
    ASSERT_DOUBLE_EQ(file.titleX, 13, 0);
    ASSERT_DOUBLE_EQ(file.trailingX, file.size.width - 13, 0);
    double shortcut = text_width(@"Ctrl+Shift+W", 11 * f);
    ASSERT_DOUBLE_EQ(file.shortcutWidth, shortcut, 0);
    ASSERT_DOUBLE_EQ(file.size.width, fmax(13 + text_width(@"New Markdown tab", 13 * f) + 20 + shortcut + 13, 182), 0);
    ASSERT_DOUBLE_EQ([file titleEndOfRow:0], file.size.width - 13 - shortcut - 20, 0);
    ASSERT_DOUBLE_EQ([file titleEndOfRow:4], file.size.width - 13 - 10 - 20, 0);

    _CRModernMenuLayout *view = layout_in_size(view_menu(), 11);
    ASSERT_DOUBLE_EQ(view.size.height, 4 * 24 + 6, 0);
    ASSERT_DOUBLE_EQ(view.size.width, 182, 0);
    _CRModernMenuLayout *context = layout_in_size(context_menu(), 11);
    ASSERT_DOUBLE_EQ(context.checkX, 13, 0);
    ASSERT_DOUBLE_EQ(context.iconX, 13 + 24, 0);
    ASSERT_DOUBLE_EQ(context.titleX, 13 + 48, 0);
}

static void test_a_large_font(void) {
    _CRModernMenuLayout *file = layout_in_size(file_menu(), 26);
    ASSERT_DOUBLE_EQ(file.factor, 2, 0);
    ASSERT_DOUBLE_EQ(file.rows[0].frame.size.height, 52, 0);
    ASSERT_DOUBLE_EQ(file.rows[4].frame.size.height, 52, 0);
    ASSERT_DOUBLE_EQ(file.rows[8].frame.size.height, 3, 0);
    ASSERT_DOUBLE_EQ(NSMinY(file.rows[0].frame), 3, 0);
    ASSERT_DOUBLE_EQ(file.titleX, 1 + 4 + 20, 0);
    double shortcut = text_width(@"Ctrl+Shift+W", 22);
    ASSERT_DOUBLE_EQ(file.size.width, fmax(25 + text_width(@"New Markdown tab", 26) + 48 + shortcut + 25, 430), 0);
    _CRModernMenuLayout *context = layout_in_size(context_menu(), 26);
    ASSERT_DOUBLE_EQ(context.iconX, 25 + 56, 0);
    ASSERT_DOUBLE_EQ(context.titleX, 25 + 112, 0);
    ASSERT_EQ([context rowAtPoint:NSMakePoint(50, 3 + 52 + 48) scrollOffset:0], 1);
    /* a width which the caller asks for is no size of the text */
    _CRModernMenuOptions options = kShadow;
    options.minimumWidth = 900;
    ASSERT_DOUBLE_EQ([[_CRModernMenuLayout alloc] initWithRows:rows_of(view_menu()) options:options
                                                          font:[NSFont systemFontOfSize:26]].size.width, 900, 0);
}

/* However small the font is: the rows can be hit, and the text can be read */
static void test_a_tiny_font_has_limits(void) {
    static const double sizes[] = { 1, 5, 9 };
    for (int i = 0; i < 3; i++) {
        _CRModernMenuLayout *layout = layout_in_size(file_menu(), sizes[i]);
        ASSERT_DOUBLE_EQ(layout.factor, 9.0 / 13, 1e-9);
        ASSERT_DOUBLE_EQ(layout.rows[0].frame.size.height, 24, 0);
        ASSERT_DOUBLE_EQ(layout.rows[4].frame.size.height, 24, 0);
    }
}

static void test_the_default_font_changes_nothing(void) {
    NSArray *fonts = @[ [NSFont menuFontOfSize:0], [NSFont systemFontOfSize:NSFont.systemFontSize] ];
    for (NSUInteger i = 0; i <= fonts.count; i++) {
        _CRModernMenuLayout *plain = layout_of(context_menu(), kShadow);
        _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc] initWithRows:rows_of(context_menu()) options:kShadow
                                                                           font:i < fonts.count ? fonts[i] : nil];
        ASSERT_DOUBLE_EQ(layout.factor, 1, 0);
        ASSERT_TRUE(NSEqualSizes(layout.size, plain.size));
        ASSERT_DOUBLE_EQ(layout.titleX, 15 + 56, 0);
        for (NSUInteger r = 0; r < plain.rows.count; r++) {
            ASSERT_TRUE(NSEqualRects(layout.rows[r].frame, plain.rows[r].frame));
        }
        Shot a = shot_of([[_CRModernMenuView alloc] initWithMenuLayout:plain level:0], 1.5);
        Shot b = shot_of([[_CRModernMenuView alloc] initWithMenuLayout:layout level:0], 1.5);
        ASSERT_TRUE(memcmp(a.pixels, b.pixels, (size_t)a.width * (size_t)a.height * 4) == 0);
        free(a.pixels);
        free(b.pixels);
    }
}

static void test_the_bar_has_no_font_of_its_own(void) {
    [NSApplication sharedApplication];
    NSMenu *menu = main_menu();
    _CRModernMenuBarLayout *plain = [[_CRModernMenuBarLayout alloc] initWithMenu:menu width:600 askDelegate:YES];
    menu.font = [NSFont systemFontOfSize:26];
    [menu itemAtIndex:0].submenu.font = [NSFont systemFontOfSize:11];
    _CRModernMenuBarLayout *bar = [[_CRModernMenuBarLayout alloc] initWithMenu:menu width:600 askDelegate:YES];
    ASSERT_DOUBLE_EQ(bar.size.height, 28, 0);
    for (NSUInteger i = 0; i < 3; i++) ASSERT_TRUE(NSEqualRects(bar.items[i].frame, plain.items[i].frame));
}

static void test_the_font_of_the_bar_is_that_of_the_menus(void) {
    [NSApplication sharedApplication];
    NSFont *font = [NSFont menuBarFontOfSize:0];
    ASSERT_TRUE([font isEqual:[NSFont menuFontOfSize:0]]);
    ASSERT_TRUE(!font.bold);
    ASSERT_DOUBLE_EQ(font.pointSize, 13, 0);
    ASSERT_TRUE([[NSFont menuBarFontOfSize:20] isEqual:[NSFont menuFontOfSize:20]]);
    ASSERT_DOUBLE_EQ([NSFont menuBarFontOfSize:20].pointSize, 20, 0);
    /* and the bar is drawn with it */
    ASSERT_DOUBLE_EQ(_CRModernMenuBarFontSize(), 13, 0);
    ASSERT_EQ(_CRModernMenuBarFontTraits(), 0);
}

/* Where something is drawn in a part of the menu, in points of the menu */
static NSRect ink_box(Shot shot, _CRModernMenuView *view, NSRect part, uint32_t background) {
    double step = 1 / shot.scale, x0 = NSMaxX(part), y0 = NSMaxY(part), x1 = NSMinX(part), y1 = NSMinY(part);
    for (double y = NSMinY(part); y < NSMaxY(part); y += step) {
        for (double x = NSMinX(part); x < NSMaxX(part); x += step) {
            if (distance(menu_pixel(shot, view, x, y), background) < 50) continue;
            x0 = fmin(x0, x);
            y0 = fmin(y0, y);
            x1 = fmax(x1, x + step);
            y1 = fmax(y1, y + step);
        }
    }
    return NSMakeRect(x0, y0, x1 - x0, y1 - y0);
}

static void test_pixels_of_other_sizes(void) {
    /* the squares of check mark and arrow, the icon, the thickness of the lines */
    static const struct { double font, factor, glyph, icon, line; } sizes[] = {
        { 13, 1, 12, 16, 1 }, { 11, 11.0 / 13, 10, 14, 1 }, { 26, 2, 24, 32, 2 },
    };
    for (int i = 0; i < 3; i++) {
        const double scale = 4, glyph = sizes[i].glyph;
        _CRModernMenuLayout *layout = layout_in_size(context_menu(), sizes[i].font);
        _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout level:0];
        view.accessKeys = @[ @"", @"", @"X" ];
        Shot shot = shot_of(view, scale);
        const uint32_t background = 0xFFF9F9F9;
        NSRect row = [layout highlightOfRow:1];
        /* the check mark: from 1.6 to 10.4 and from 3.9 to 9.9 of 12, and the line around it */
        NSRect box = ink_box(shot, view, NSMakeRect(layout.checkX, NSMinY(row), glyph, row.size.height), background);
        ASSERT_DOUBLE_EQ(box.size.width, 8.8 * glyph / 12 + sizes[i].line, 0.6);
        ASSERT_DOUBLE_EQ(box.size.height, 6.0 * glyph / 12 + sizes[i].line, 0.8);
        ASSERT_DOUBLE_EQ(NSMidY(box), NSMidY(row), 1.5 * sizes[i].factor);
        /* the capitals: their height, and in the middle of the row */
        box = ink_box(shot, view, NSMakeRect(layout.titleX, NSMinY(row), 20 * sizes[i].factor, row.size.height), background);
        ASSERT_TRUE(box.size.height > 0.6 * 13 * sizes[i].factor && box.size.height < 0.85 * 13 * sizes[i].factor);
        ASSERT_DOUBLE_EQ(NSMidY(box), NSMidY(row), 1.5 * sizes[i].factor);
        /* the icon */
        row = [layout highlightOfRow:2];
        box = ink_box(shot, view, NSMakeRect(layout.iconX - 4, NSMinY(row), 28 * sizes[i].factor, row.size.height), background);
        ASSERT_DOUBLE_EQ(NSMinX(box), layout.iconX, 0.3);
        ASSERT_DOUBLE_EQ(box.size.width, sizes[i].icon, 0.3);
        ASSERT_DOUBLE_EQ(box.size.height, sizes[i].icon, 0.3);
        ASSERT_DOUBLE_EQ(NSMidY(box), NSMidY(row), 1);
        /* the arrow: from 4.7 to 8.9 and from 1.6 to 10.4 */
        row = [layout highlightOfRow:4];
        box = ink_box(shot, view, NSMakeRect(layout.trailingX - glyph, NSMinY(row), glyph, row.size.height), background);
        ASSERT_DOUBLE_EQ(box.size.width, 4.2 * glyph / 12 + sizes[i].line, 0.8);
        ASSERT_DOUBLE_EQ(box.size.height, 8.8 * glyph / 12 + sizes[i].line, 0.8);
        ASSERT_DOUBLE_EQ(NSMidY(box), NSMidY(row), 1);
        /* the label of an access key: 20 high */
        row = layout.rows[2].frame;
        box = ink_box(shot, view, NSMakeRect(1, NSMinY(row), 2, row.size.height), background);
        ASSERT_DOUBLE_EQ(box.size.height, round(20 * sizes[i].factor), 0.3);
        ASSERT_DOUBLE_EQ(NSMidY(box), NSMidY(row), 0.6);
        /* the corner and the border are the same in all sizes */
        ASSERT_TRUE((menu_pixel(shot, view, 0, 0) >> 24) < 0x40);
        ASSERT_PIXEL(menu_pixel(shot, view, 1, 20), background, 0);
        ASSERT_PIXEL(menu_pixel(shot, view, 8, 1), background, 0);
        free(shot.pixels);
    }
}

/* How much of its colour a glyph puts into a part of the menu, in square points; full: the distance of that colour from the
   background */
static double ink_area(Shot shot, _CRModernMenuView *view, NSRect part, uint32_t background, int full) {
    double sum = 0, step = 1 / shot.scale;
    int rows = (int)round(part.size.height * shot.scale), columns = (int)round(part.size.width * shot.scale);
    for (int j = 0; j < rows; j++) {
        for (int i = 0; i < columns; i++) {
            sum += distance(menu_pixel(shot, view, NSMinX(part) + (i + 0.5) * step, NSMinY(part) + (j + 0.5) * step), background);
        }
    }
    return sum / full * step * step;
}

/* A line of a point is 1.5 pixels wide at a scale of 1.5, not one */
static void test_the_glyphs_are_as_strong_at_every_scale(void) {
    static const double scales[] = { 1, 1.25, 1.5, 1.75, 2 };
    const uint32_t background = 0xFFF9F9F9;
    _CRModernMenuLayout *layout = layout_of(context_menu(), kShadow);
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout level:0];
    NSRect check = [layout highlightOfRow:1], arrow = [layout highlightOfRow:4];
    check.origin.x = layout.checkX - 1;
    arrow.origin.x = layout.trailingX - 12;
    check.size.width = arrow.size.width = 13;
    Shot large = shot_of(view, 8);
    int full = ink(large, view, check, background);
    double wantedCheck = ink_area(large, view, check, background, full);
    double wantedArrow = ink_area(large, view, arrow, background, full);
    free(large.pixels);
    /* the lengths of their lines (4.0 and 8.4, 6.1 and 6.1) and the round ends */
    ASSERT_DOUBLE_EQ(wantedCheck, 13.2, 0.5);
    ASSERT_DOUBLE_EQ(wantedArrow, 13.0, 0.5);
    for (unsigned i = 0; i < sizeof(scales) / sizeof(scales[0]); i++) {
        Shot shot = shot_of(view, scales[i]);
        double checkArea = ink_area(shot, view, check, background, full);
        double arrowArea = ink_area(shot, view, arrow, background, full);
        free(shot.pixels);
        if (fabs(checkArea - wantedCheck) > 1 || fabs(arrowArea - wantedArrow) > 1) {
            fprintf(stderr, "  scale %.2f: %.2f of %.2f, %.2f of %.2f\n", scales[i], checkArea, wantedCheck, arrowArea, wantedArrow);
        }
        ASSERT_DOUBLE_EQ(checkArea, wantedCheck, 1);
        ASSERT_DOUBLE_EQ(arrowArea, wantedArrow, 1);
    }
}

static void test_pixels_of_the_bar(void) {
    [NSApplication sharedApplication];
    _CRModernMenuBarLayout *layout = [[_CRModernMenuBarLayout alloc] initWithMenu:main_menu() width:300 askDelegate:YES];
    _CRModernMenuBarView *bar = [[_CRModernMenuBarView alloc] initWithBarLayout:layout];
    int edit = (int)NSMinX(layout.items[1].frame), view = (int)NSMinX(layout.items[2].frame);
    for (int dark = 0; dark < 2; dark++) {
        uint32_t background = dark ? 0xFF2C2C2C : 0xFFF8F8F8, strong = dark ? 0xFF383838 : 0xFFEFEFEF;
        uint32_t weak = dark ? 0xFF343434 : 0xFFF2F2F2;
        bar.dark = dark != 0;
        bar.highlightedItem = 1;
        bar.openItem = 2;
        Shot shot = shot_of(bar, 1);
        ASSERT_PIXEL(pixel(shot, 1, 1), background, 0);
        ASSERT_PIXEL(pixel(shot, 8, 4), background, 0);
        ASSERT_PIXEL(pixel(shot, edit + 5, 0), strong, 1); /* the whole height */
        ASSERT_PIXEL(pixel(shot, edit + 5, 27), strong, 1);
        ASSERT_PIXEL(pixel(shot, edit - 4, 16), background, 0); /* the item before it */
        ASSERT_PIXEL(pixel(shot, view + 5, 16), weak, 0); /* open, and the pointer is somewhere else */
        ASSERT_TRUE(distance(pixel(shot, edit, 0), strong) > 3); /* a round corner */
        free(shot.pixels);
        bar.highlightedItem = 2; /* the pointer comes to the open item, and the button is pressed there */
        for (int pressed = 0; pressed < 2; pressed++) {
            bar.pressed = pressed != 0;
            shot = shot_of(bar, 1);
            ASSERT_PIXEL(pixel(shot, view + 5, 16), strong, 0);
            ASSERT_PIXEL(pixel(shot, edit + 5, 16), background, 0);
            free(shot.pixels);
        }
        bar.pressed = NO;
        bar.highlightedItem = bar.openItem = -1;
    }
    bar.dark = NO;
    Shot before = shot_of(bar, 1);
    bar.accessKeys = @[ @"F", @"I", @"Q" ];
    Shot after = shot_of(bar, 1);
    int under_file = 0, under_edit = 0, under_view = 0;
    for (int y = 0; y < 28; y++) {
        for (int x = 0; x < 300; x++) {
            if (distance(pixel(before, x, y), pixel(after, x, y)) == 0) continue;
            if (x < edit) under_file++;
            else if (x < view) under_edit++;
            else under_view++;
        }
    }
    ASSERT_TRUE(under_file >= 4 && under_edit >= 2 && under_edit < under_file && under_view == 0);
    free(before.pixels);
    free(after.pixels);
    bar.accessKeys = nil;
    bar.drawsBackground = NO;
    bar.focusedItem = 0;
    after = shot_of(bar, 1);
    ASSERT_EQ(pixel(after, 200, 16), 0);
    ASSERT_PIXEL(over(pixel(after, 4, 16), 0xFFF8F8F8), 0xFF1A1A1A, 1); /* the frame: at the edge of the item */
    ASSERT_PIXEL(over(pixel(after, 15, 0), 0xFFF8F8F8), 0xFF1A1A1A, 1);
    ASSERT_EQ(pixel(after, 3, 16), 0);
    ASSERT_PIXEL(over(pixel(after, edit - 1, 16), 0xFFF8F8F8), 0xFF1A1A1A, 1);
    ASSERT_EQ(pixel(after, edit, 16), 0);
    free(after.pixels);
}

/* --- Search results --- */

static NSString *fitted(NSString *text, NSUInteger titleStart, NSRange bold, CGFloat width, NSString **boldText) {
    NSArray<NSValue *> *ranges = nil;
    NSString *shown = _CRModernMenuFitResult(text, titleStart, @[ [NSValue valueWithRange:bold] ], width, &ranges);
    NSMutableString *all = [NSMutableString string];
    for (NSValue *value in ranges) [all appendString:[shown substringWithRange:value.rangeValue]];
    *boldText = all;
    return shown;
}

static void test_long_results_are_cut(void) {
    NSString *text = @"View > Playback Order > Shuffle the Tracks of Each Album", *bold = nil;
    NSUInteger start = [text rangeOfString:@"Shuffle"].location;
    NSRange album = [text rangeOfString:@"Album"];
    ASSERT_STR_EQ(fitted(text, start, album, 2000, &bold).UTF8String, text.UTF8String);
    ASSERT_STR_EQ(bold.UTF8String, "Album");
    /* what it is in gives way first, at its end; some letters of it stay, and the whole title */
    CGFloat title = _CRModernMenuTextWidth([text substringFromIndex:start], 13);
    NSString *shown = fitted(text, start, album, title + 80, &bold);
    ASSERT_TRUE(shown.length < text.length);
    ASSERT_TRUE([shown hasPrefix:@"View"]);
    ASSERT_TRUE([shown hasSuffix:@"… > Shuffle the Tracks of Each Album"]);
    ASSERT_STR_EQ(bold.UTF8String, "Album");
    /* the title just fits, with nothing left of the other */
    NSString *least = [@"… > " stringByAppendingString:[text substringFromIndex:start]];
    CGFloat just = 0;
    while (![fitted(text, start, album, just, &bold) isEqualToString:least]) {
        just++;
        ASSERT_TRUE(just < 1000);
    }
    ASSERT_TRUE(just >= _CRModernMenuTextWidth(least, 13) - 1 && just <= _CRModernMenuTextWidth(least, 13) + 12);
    /* one point less: the title is cut, but not at its end and not in what matched */
    shown = fitted(text, start, album, just - 1, &bold);
    ASSERT_TRUE([shown hasPrefix:@"… > Shuffle"] && [shown hasSuffix:@" Album"]);
    ASSERT_TRUE([[shown substringFromIndex:4] rangeOfString:@"…"].location != NSNotFound);
    ASSERT_STR_EQ(bold.UTF8String, "Album");
    /* also when that is in the middle */
    NSRange tracks = [text rangeOfString:@"Tracks of"];
    for (CGFloat width = just - 1; width > 150; width -= 10) {
        shown = fitted(text, start, tracks, width, &bold);
        ASSERT_STR_EQ(bold.UTF8String, "Tracks of");
        ASSERT_TRUE([shown rangeOfString:@"Tracks of"].location != NSNotFound);
        ASSERT_TRUE(_CRModernMenuTextWidth(shown, 13) <= width);
    }
    /* no half characters, whatever the width */
    NSString *faces = @"A > 😀😀😀😀😀😀😀😀";
    for (int width = 1; width < 200; width += 7) {
        shown = fitted(faces, 4, NSMakeRange(4, 2), width, &bold);
        ASSERT_TRUE(shown.UTF8String != NULL && [shown rangeOfString:@"\uFFFD"].location == NSNotFound);
        for (NSUInteger i = 0; i < shown.length; i++) {
            unichar c = [shown characterAtIndex:i];
            if (c >= 0xd800 && c < 0xdc00) {
                ASSERT_TRUE(i + 1 < shown.length && [shown characterAtIndex:i + 1] >= 0xdc00);
                i++;
            } else {
                ASSERT_TRUE(c < 0xdc00 || c > 0xdfff);
            }
        }
    }
}

static void test_a_result_can_be_chosen_when_disabled(void) {
    _CRModernMenuRow *row = [_CRModernMenuRow rowWithResult:@"Edit > Paste" titleStart:7 boldRanges:@[] shortcut:@"Ctrl+V"
                                               opensSubmenu:NO enabled:NO];
    ASSERT_TRUE(row.selectable && !row.enabled && !row.hasSubmenu);
    ASSERT_TRUE(![_CRModernMenuRow spaceRowWithHeight:20].selectable);
    _CRModernMenuOptions options = { _CRModernMenuStylePlain, 200, 200, 0 };
    _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc] initWithRows:@[ row, [_CRModernMenuRow spaceRowWithHeight:20] ]
                                                                    options:options];
    ASSERT_EQ((int)layout.size.width, 200);
    ASSERT_EQ((int)layout.rows[1].frame.size.height, 20);
    ASSERT_STR_EQ(layout.rows[0].shownText.UTF8String, "Edit > Paste");
}

/* The shortcut of another result takes no room from the text, and all rows have one height */
static void test_a_result_has_the_width_of_its_row(void) {
    NSString *text = @"A submenu with a name > A title with some more words in it";
    _CRModernMenuRow *wide = [_CRModernMenuRow rowWithResult:text titleStart:24 boldRanges:@[] shortcut:nil opensSubmenu:NO enabled:YES];
    _CRModernMenuRow *other = [_CRModernMenuRow rowWithResult:@"Other" titleStart:0 boldRanges:@[] shortcut:@"Ctrl+Alt+Shift+F12"
                                                 opensSubmenu:NO enabled:YES];
    _CRModernMenuRow *arrow = [_CRModernMenuRow rowWithResult:@"Sub" titleStart:0 boldRanges:@[] shortcut:nil opensSubmenu:YES enabled:YES];
    CGFloat alone = [[_CRModernMenuLayout alloc] initWithRows:@[ wide ] options:kPlain].size.width;
    _CRModernMenuOptions options = { _CRModernMenuStylePlain, alone, alone, 0 };
    _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc] initWithRows:@[ wide, other, arrow ] options:options];
    ASSERT_STR_EQ(layout.rows[0].shownText.UTF8String, text.UTF8String);
    for (_CRModernMenuRow *row in layout.rows) ASSERT_EQ((int)row.frame.size.height, 26);
}

/* As in a window of a screen with this scale. With GTK the letters are not where they are in a bitmap whose transform has
   the scale: the surface has it. */
static Shot shot_in_window_of(NSView *view, double scale) {
#ifdef CR_GTK
    Shot shot = new_shot(view.frame.size.width, view.frame.size.height, scale);
    cairo_surface_t *surface = cairo_image_surface_create_for_data((unsigned char *)shot.pixels, CAIRO_FORMAT_ARGB32, shot.width,
                                                                   shot.height, shot.width * 4);
    cairo_surface_set_device_scale(surface, scale, scale);
    cairo_t *cr = cairo_create(surface);
    _CRGraphicsContextPush(cr, view.frame.size.height, YES);
    [view drawRect:view.bounds];
    _CRGraphicsContextPop();
    cairo_destroy(cr);
    cairo_surface_destroy(surface);
    return shot;
#else
    return shot_of(view, scale);
#endif
}

/* Where the last letter of a result begins; bold: that letter */
static double start_of_last_letter(NSString *text, BOOL bold, double scale) {
    NSArray<NSValue *> *ranges = bold ? @[ [NSValue valueWithRange:NSMakeRange(text.length - 1, 1)] ] : @[];
    _CRModernMenuRow *row = [_CRModernMenuRow rowWithResult:text titleStart:0 boldRanges:ranges shortcut:nil opensSubmenu:NO enabled:YES];
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:[[_CRModernMenuLayout alloc] initWithRows:@[ row ] options:kPlain]
                                                                      level:0];
    Shot shot = shot_in_window_of(view, scale);
    double first = -1, before = -1;
    for (double x = view.menuLayout.size.width - 4; x > 4; x -= 1 / scale) {
        if (ink(shot, view, NSMakeRect(x, 6, 1 / scale, 20), 0xFFF9F9F9) >= 60) first = x;
        else if (first >= 0 && before < 0) before = first; /* (the first column without ink left of it) */
    }
    free(shot.pixels);
    return before;
}

/* A bold part begins where the same letters which are not bold would, at every scale */
static void test_bold_parts_are_not_too_near(void) {
    [NSApplication sharedApplication];
    NSString *text = @"Error or mirror or terror or horror H";
    for (int scale = 1; scale <= 2; scale++) {
        double regular = start_of_last_letter(text, NO, scale), bold = start_of_last_letter(text, YES, scale);
        ASSERT_TRUE(regular > 100);
        ASSERT_DOUBLE_EQ(bold, regular, 1);
    }
}

/* --- Pictures --- */

static unsigned char *chunk(unsigned char *out, const char *type, const unsigned char *data, size_t length) {
    for (int i = 0; i < 4; i++) *out++ = (unsigned char)(length >> (24 - 8 * i));
    memcpy(out, type, 4);
    if (length) memcpy(out + 4, data, length);
    uLong crc = crc32(crc32(0, NULL, 0), out, (uInt)(length + 4));
    out += 4 + length;
    for (int i = 0; i < 4; i++) *out++ = (unsigned char)(crc >> (24 - 8 * i));
    return out;
}

static void write_png(Shot shot, NSString *path) {
    size_t row = (size_t)shot.width * 3 + 1, size = row * (size_t)shot.height;
    unsigned char *raw = calloc(size, 1);
    for (int y = 0; y < shot.height; y++) {
        for (int x = 0; x < shot.width; x++) {
            uint32_t p = pixel(shot, x, y);
            unsigned char *out = raw + (size_t)y * row + 1 + x * 3;
            out[0] = (unsigned char)(p >> 16);
            out[1] = (unsigned char)(p >> 8);
            out[2] = (unsigned char)p;
        }
    }
    uLongf packed = compressBound((uLong)size);
    unsigned char *data = malloc(packed), *png = malloc(packed + 100);
    compress(data, &packed, raw, (uLong)size);
    memcpy(png, "\x89PNG\r\n\x1a\n", 8);
    unsigned char head[13] = { 0, 0, (unsigned char)(shot.width >> 8), (unsigned char)shot.width, 0, 0,
                               (unsigned char)(shot.height >> 8), (unsigned char)shot.height, 8, 2, 0, 0, 0 };
    unsigned char *end = chunk(png + 8, "IHDR", head, 13);
    end = chunk(end, "IDAT", data, packed);
    end = chunk(end, "IEND", NULL, 0);
    FILE *file = fopen(path.UTF8String, "wb");
    if (file) {
        fwrite(png, 1, (size_t)(end - png), file);
        fclose(file);
    }
    free(raw);
    free(data);
    free(png);
}

static void place_menu(Shot shot, _CRModernMenuView *view, double x, double y) {
    draw_into(shot, view, NSMakePoint(x - view.insets.left, y - view.insets.top), view.bounds);
}

/* The menus below the bar of a window: the File menu with the pointer on the second row (keys: with access keys and a row chosen
   by the keyboard), the View menu with a submenu */
static void test_pictures(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) return;
    [NSApplication sharedApplication];
    static const char *const names[] = { "file", "view", "keys" };
    for (int i = 0; i < 2 * 2 * 2 * 3; i++) {
        BOOL dark = i & 1, plain = (i & 4) != 0;
        double scale = i & 2 ? 2 : 1;
        int what = i / 8;
        _CRModernMenuOptions options = plain ? kPlain : kShadow;
        double width = what == 1 ? 610 : 330, height = what == 1 ? 220 : 510;
        Shot shot = new_shot(width, height, scale);
        for (int k = 0; k < shot.width * shot.height; k++) shot.pixels[k] = kLook[dark].window;

        const double left = 20;
        _CRModernMenuBarLayout *items = [[_CRModernMenuBarLayout alloc] initWithMenu:main_menu() width:width - left askDelegate:YES];
        _CRModernMenuBarView *bar = [[_CRModernMenuBarView alloc] initWithBarLayout:items];
        bar.dark = dark;
        int open = what == 1 ? 2 : 0;
        bar.openItem = open;
        if (what == 2) bar.accessKeys = @[ @"F", @"E", @"V" ];
        draw_into(shot, bar, NSMakePoint(left, 0), bar.bounds);

        double x = left + NSMinX(items.items[(NSUInteger)open].frame), y = 28;
        _CRModernMenuView *menu = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(what == 1 ? view_menu() : file_menu(), options)
                                                                          level:0];
        menu.dark = dark;
        if (what == 0) menu.highlightedRow = 1;
        if (what == 1) menu.openRow = 0;
        if (what == 2) {
            menu.focusedRow = 0;
            menu.accessKeys = @[ @"N", @"W", @"M", @"O", @"R", @"S", @"A", @"L", @"", @"U", @"P", @"", @"C", @"E", @"X" ];
        }
        place_menu(shot, menu, x, y);
        if (what == 1) {
            _CRModernMenuView *submenu = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(zoom_menu(), options) level:1];
            submenu.dark = dark;
            place_menu(shot, submenu, x + menu.menuLayout.size.width - 4, y + 3);
        }
        write_png(shot, [NSString stringWithFormat:@"%s/modern-%s-%s-%s-%dx.png", folder, names[what], plain ? "plain" : "shadow",
                                                   dark ? "dark" : "light", (int)scale]);
        free(shot.pixels);
    }
}

/* The same context menu in the default size and in that of the small system font */
static void test_pictures_of_sizes(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) return;
    NSMenu *context = context_menu();
    [context itemAtIndex:1].title = @"Repeat";
    [context itemAtIndex:2].title = @"Add to playlist";
    [context itemAtIndex:2].image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        [[NSColor colorWithRed:0.15 green:0.5 blue:0.9 alpha:1] set];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(0.5, 0.5, 15, 15)] fill];
        [[NSColor whiteColor] set];
        NSRectFill(NSMakeRect(4, 7, 8, 2));
        NSRectFill(NSMakeRect(7, 4, 2, 8));
        return YES;
    }];
    for (int i = 0; i < 4; i++) {
        BOOL dark = i & 1;
        Shot shot = new_shot(540, 220, i & 2 ? 2 : 1);
        for (int k = 0; k < shot.width * shot.height; k++) shot.pixels[k] = kLook[dark].window;
        double x = 24;
        for (int small = 0; small < 2; small++) {
            _CRModernMenuLayout *layout = layout_in_size(context, small ? NSFont.smallSystemFontSize : 0);
            _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout level:0];
            view.dark = dark;
            view.highlightedRow = 1;
            view.openRow = 4;
            place_menu(shot, view, x, 16);
            x += layout.size.width + 40;
        }
        write_png(shot, [NSString stringWithFormat:@"%s/modern-sizes-%s-%dx.png", folder, dark ? "dark" : "light",
                                                   i & 2 ? 2 : 1]);
        free(shot.pixels);
    }
}

/* --- The menus which show where a search result is --- */

#define CR_TEST_ARROW_WIDTH 30
#define CR_TEST_ARROW_HEIGHT 28

#define ASSERT_PLACE(frame, left, top) \
    do { \
        ASSERT_EQ((int)NSMinX(frame), (left)); \
        ASSERT_EQ((int)NSMinY(frame), (top)); \
    } while (0)

/* Three menus of 240 x 200, in each of which the row at 100, 32 high, leads on */
static BOOL place_three(CGFloat title, CGFloat search, CGFloat right, BOOL upwards, NSRect frames[3]) {
    _CRModernMenuResultRoom room = { NSMakeRect(0, 30, right, 700), NSMakeRect(search, 30, 400, 300),
                                     NSMakeRect(title, 0, 50, 30), upwards };
    const NSSize sizes[] = { { 240, 200 }, { 240, 200 }, { 240, 200 } };
    const NSRect rows[] = { { { 1, 100 }, { 238, 32 } }, { { 1, 100 }, { 238, 32 } }, { { 1, 100 }, { 238, 32 } } };
    return _CRModernMenuPlaceResult(room, sizes, rows, 3, frames);
}

static void test_places_of_the_menus_of_a_result(void) {
    NSRect f[3];
    /* room everywhere: under the title, and submenus to the right */
    ASSERT_TRUE(place_three(100, 900, 1300, NO, f));
    ASSERT_PLACE(f[0], 100, 30);
    ASSERT_PLACE(f[1], 336, 127); /* (its first row is 3 below its edge, in line with the row which leads to it) */
    ASSERT_PLACE(f[2], 572, 224);
    /* the menu with the results is near: the first one ends at it, the submenus go to the left */
    ASSERT_TRUE(place_three(500, 600, 1300, NO, f));
    ASSERT_PLACE(f[0], 360, 30);
    ASSERT_PLACE(f[1], 124, 127);
    /* no room at the left edge: to the right again, over the first menu, but not over the row which leads to it */
    ASSERT_PLACE(f[2], 360, 224);
    /* no room to the left of the results: to the right of them */
    ASSERT_TRUE(place_three(50, 150, 1300, NO, f));
    ASSERT_PLACE(f[0], 550, 30);
    ASSERT_PLACE(f[1], 786, 127);
    ASSERT_PLACE(f[2], 1022, 224);
    /* only as wide as one menu there */
    ASSERT_TRUE(place_three(50, 150, 800, NO, f));
    ASSERT_PLACE(f[0], 550, 30);
    ASSERT_PLACE(f[1], 560, 162);
    ASSERT_PLACE(f[2], 560, 294);
    /* on the bar */
    ASSERT_TRUE(place_three(100, 900, 1300, YES, f));
    ASSERT_PLACE(f[0], 100, 530);
    /* nowhere */
    ASSERT_TRUE(!place_three(50, 150, 700, NO, f));

    /* The row right below the one which leads to the second menu leads on: the third menu goes back over the first one, and
       begins at that row instead of a little above it, where it would touch the other */
    _CRModernMenuResultRoom room = { NSMakeRect(0, 30, 1300, 700), NSMakeRect(600, 30, 400, 300), NSMakeRect(500, 0, 50, 30), NO };
    const NSSize sizes[] = { { 240, 200 }, { 240, 70 }, { 240, 70 } };
    const NSRect rows[] = { { { 1, 3 }, { 238, 32 } }, { { 1, 35 }, { 238, 32 } }, { { 1, 3 }, { 238, 32 } } };
    ASSERT_TRUE(_CRModernMenuPlaceResult(room, sizes, rows, 3, f));
    ASSERT_PLACE(f[1], 124, 30);
    ASSERT_PLACE(f[2], 360, 65);
}

/* Where there is no room below the row a submenu is above it, and it never leaves the screen */
static void test_place_of_a_high_submenu_of_a_result(void) {
    _CRModernMenuResultRoom room = { NSMakeRect(0, 30, 800, 700), NSMakeRect(300, 30, 400, 300), NSMakeRect(20, 0, 50, 30), NO };
    NSSize sizes[] = { { 240, 700 }, { 240, 300 } };
    NSRect rows[] = { { { 1, 600 }, { 238, 32 } }, { { 1, 0 }, { 238, 32 } } };
    NSRect f[2];
    ASSERT_TRUE(_CRModernMenuPlaceResult(room, sizes, rows, 2, f));
    ASSERT_PLACE(f[0], 20, 30);
    ASSERT_PLACE(f[1], 44, 330);
    sizes[1].height = 690;
    ASSERT_TRUE(_CRModernMenuPlaceResult(room, sizes, rows, 2, f));
    ASSERT_PLACE(f[1], 44, 40);

    /* The third one has to cover one of the rows: then not that of its own menu */
    const NSSize three[] = { { 240, 100 }, { 240, 60 }, { 240, 60 } };
    const NSRect at[] = { { { 1, 0 }, { 238, 32 } }, { { 1, 28 }, { 238, 32 } }, { { 1, 0 }, { 238, 32 } } };
    NSRect g[3];
    room = (_CRModernMenuResultRoom){ NSMakeRect(0, 0, 900, 100), NSMakeRect(300, 0, 600, 100), NSMakeRect(20, 100, 50, 30), YES };
    ASSERT_TRUE(_CRModernMenuPlaceResult(room, three, at, 3, g));
    ASSERT_PLACE(g[1], 44, 32);
    ASSERT_PLACE(g[2], 60, 0);
    ASSERT_TRUE(NSMaxY(g[2]) <= NSMinY(g[1]) + 28);
}

static void test_the_arrow_of_a_result(void) {
    NSRect all = NSMakeRect(0, 0, CR_TEST_ARROW_WIDTH, CR_TEST_ARROW_HEIGHT), found = NSZeroRect;
    for (NSValue *corner in _CRModernMenuMarkerOutline()) {
        NSPoint p = corner.pointValue;
        ASSERT_TRUE(p.x >= 0 && p.y >= 0 && p.x <= all.size.width && p.y <= all.size.height);
        found.size.width = MAX(found.size.width, p.x);
        found.size.height = MAX(found.size.height, p.y);
    }
    ASSERT_TRUE(NSEqualRects(found, all));
    NSPoint tip = _CRModernMenuMarkerOutline().firstObject.pointValue;
    ASSERT_TRUE(tip.x == 0 && tip.y == all.size.height / 2);
}

/* --- A theme with a high contrast --- */

/* As 0xRRGGBB: background, text, detail, disabled, border, highlight, its text, field, its text */
typedef struct {
    uint32_t c[9];
} Contrast;

static CRThemeRGB rgb_of(uint32_t c) {
    return (CRThemeRGB){ ((c >> 16) & 255) / 255.0, ((c >> 8) & 255) / 255.0, (c & 255) / 255.0 };
}

static void force_contrast(Contrast t) {
    [NSApplication sharedApplication];
    CRThemeContrast colours = { rgb_of(t.c[0]), rgb_of(t.c[1]), rgb_of(t.c[2]), rgb_of(t.c[3]), rgb_of(t.c[4]),
                                rgb_of(t.c[5]), rgb_of(t.c[6]), rgb_of(t.c[7]), rgb_of(t.c[8]) };
    _CRModernMenuForceContrast(&colours);
}

/* Every colour once, so that each place tells which one it has */
#define BACKGROUND 0xFF000010u
#define TEXT 0xFFFFFFFFu
#define DETAIL 0xFFFFFF00u
#define DISABLED 0xFF20C020u
#define BORDER 0xFFFF8000u
#define HIGHLIGHT 0xFF00F0FFu
#define HIGHLIGHT_TEXT 0xFF600000u
#define FIELD 0xFF303030u
#define FIELD_TEXT 0xFFFF90FFu
static const Contrast kDistinct = { { BACKGROUND, TEXT, DETAIL, DISABLED, BORDER, HIGHLIGHT, HIGHLIGHT_TEXT, FIELD, FIELD_TEXT } };

/* How near a pixel of this part of the view comes to the colour: a text has it where it covers a whole pixel */
static int nearest(Shot shot, NSRect part, uint32_t argb) {
    int least = 255;
    for (int y = (int)(NSMinY(part) * shot.scale); y < (int)(NSMaxY(part) * shot.scale); y++) {
        for (int x = (int)(NSMinX(part) * shot.scale); x < (int)(NSMaxX(part) * shot.scale); x++) {
            least = MIN(least, distance(pixel(shot, x, y), argb));
        }
    }
    return least;
}

#define ASSERT_HAS(shot, part, argb) do { \
    int _d = nearest(shot, part, argb); \
    if (_d > 24) { \
        fprintf(stderr, "  FAIL %s:%d: no %08x there, nearest %d\n", __FILE__, __LINE__, (unsigned)(argb), _d); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

static NSImage *red_square(BOOL template) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor redColor] set];
        NSRectFill(rect);
        return YES;
    }];
    image.template = template;
    return image;
}

/* Two rows (the first one chosen in the test), a disabled one, a separator, one with a submenu */
static NSMenu *contrast_menu(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    for (int i = 0; i < 3; i++) {
        NSMenuItem *item = add(menu, @"HHHH", @"h", CTRL | SHIFT);
        item.state = NSControlStateValueOn;
        item.image = red_square(YES);
        item.enabled = i < 2;
    }
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:@""];
    add(submenu, @"HHHH", @"", 0);
    add_submenu(menu, @"HHHH", submenu).image = red_square(NO);
    return menu;
}

static void test_contrast_has_a_wider_border(void) {
    _CRModernMenuLayout *plain = layout_of(file_menu(), kPlain), *layout = layout_of(file_menu(), kContrast);
    ASSERT_DOUBLE_EQ(layout.size.height, plain.size.height + 2, 0);
    ASSERT_TRUE(layout.size.width == plain.size.width + 2 || layout.size.width == 215);
    ASSERT_TRUE(NSEqualPoints(layout.rows[0].frame.origin, NSMakePoint(2, 4)));
    ASSERT_DOUBLE_EQ(layout.rows[0].frame.size.width, layout.size.width - 4, 0);
    ASSERT_DOUBLE_EQ(layout.titleX, plain.titleX + 1, 0);
    ASSERT_DOUBLE_EQ(NSMaxY(layout.visibleRowsRect), layout.size.height - 4, 0);
    NSEdgeInsets insets = _CRModernMenuInsets(_CRModernMenuStyleContrast, 1);
    ASSERT_TRUE(insets.left == 0 && insets.right == 0 && insets.top == 0 && insets.bottom == 0);
}

static void check_contrast_menu(double scale) {
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout_of(contrast_menu(), kContrast) level:0];
    view.highlightedRow = 0;
    Shot shot = shot_of(view, scale);
    double w = view.menuLayout.size.width, h = view.menuLayout.size.height, px = 1 / scale;
    int translucent = 0;
    for (int i = 0; i < shot.width * shot.height; i++) translucent += (shot.pixels[i] >> 24) != 255;
    ASSERT_EQ(translucent, 0);
    /* the border: 2 wide, with square corners */
    const double inside[] = { 0, 2 - px };
    for (int i = 0; i < 2; i++) {
        ASSERT_PIXEL(menu_pixel(shot, view, inside[i], inside[i]), BORDER, 0);
        ASSERT_PIXEL(menu_pixel(shot, view, inside[i], 60), BORDER, 0);
        ASSERT_PIXEL(menu_pixel(shot, view, w - px - inside[i], h - px - inside[i]), BORDER, 0);
    }
    ASSERT_PIXEL(menu_pixel(shot, view, 2, 2), BACKGROUND, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, w - 2 - px, h - 2 - px), BACKGROUND, 0);

    double check = view.menuLayout.checkX, icon = view.menuLayout.iconX, title = view.menuLayout.titleX;
    double shortcut = view.menuLayout.trailingX - view.menuLayout.shortcutWidth;
    static const uint32_t text[3] = { HIGHLIGHT_TEXT, TEXT, DISABLED }, detail[3] = { HIGHLIGHT_TEXT, DETAIL, DISABLED };
    for (int i = 0; i < 3; i++) {
        double y = NSMinY([view rectOfRow:i]);
        ASSERT_PIXEL(menu_pixel(shot, view, title - 4, y + 13), i == 0 ? HIGHLIGHT : BACKGROUND, 0);
        ASSERT_HAS(shot, NSMakeRect(check, y + 5, 12, 16), text[i]);
        ASSERT_PIXEL(menu_pixel(shot, view, icon + 8, y + 13), text[i], 1); /* a template */
        ASSERT_HAS(shot, NSMakeRect(title, y + 3, 40, 20), text[i]);
        ASSERT_HAS(shot, NSMakeRect(shortcut, y + 3, view.menuLayout.shortcutWidth, 20), detail[i]);
    }
    double line = NSMinY([view rectOfRow:3]) + 1, last = NSMinY([view rectOfRow:4]);
    ASSERT_PIXEL(menu_pixel(shot, view, 2, line), BORDER, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, w / 2, line), BORDER, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, icon + 8, last + 13), 0xFFFF0000, 1); /* colours of its own */
    ASSERT_HAS(shot, NSMakeRect(view.menuLayout.trailingX - 12, last + 5, 12, 16), TEXT);
    free(shot.pixels);

    /* a row chosen by the keyboard, one whose submenu is open, and a pressed one, are as the one with the pointer */
    view.highlightedRow = -1;
    view.focusedRow = 1;
    shot = shot_of(view, scale);
    double top = NSMinY([view rectOfRow:1]);
    ASSERT_PIXEL(menu_pixel(shot, view, w / 2, top + 2 - px), BACKGROUND, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, w / 2, top + 2), HIGHLIGHT, 0);
    ASSERT_PIXEL(menu_pixel(shot, view, title - 4, top + 13), HIGHLIGHT, 0);
    ASSERT_HAS(shot, NSMakeRect(title, top + 3, 40, 20), HIGHLIGHT_TEXT);
    free(shot.pixels);
    view.highlightedRow = 1;
    view.focusedRow = -1;
    view.pressed = YES;
    shot = shot_of(view, scale);
    ASSERT_PIXEL(menu_pixel(shot, view, title - 4, top + 13), HIGHLIGHT, 0);
    free(shot.pixels);
    view.highlightedRow = -1;
    view.pressed = NO;
    view.openRow = 4;
    view.accessKeys = @[ @"", @"", @"H" ];
    shot = shot_of(view, scale);
    ASSERT_PIXEL(menu_pixel(shot, view, title - 4, last + 13), HIGHLIGHT, 0);
    ASSERT_HAS(shot, NSMakeRect(title, last + 3, 40, 20), HIGHLIGHT_TEXT);
    ASSERT_HAS(shot, NSMakeRect(view.menuLayout.trailingX - 12, last + 5, 12, 16), HIGHLIGHT_TEXT);
    double middle = NSMidY([view rectOfRow:2]);
    ASSERT_PIXEL(menu_pixel(shot, view, 2, middle - 9), DETAIL, 0);
    ASSERT_HAS(shot, NSMakeRect(2, middle - 8, 14, 16), BACKGROUND);
    free(shot.pixels);
}

static void test_contrast_colours_of_a_menu(void) {
    force_contrast(kDistinct);
    check_contrast_menu(1);
    if (!g_current_test_failed) check_contrast_menu(2);
    _CRModernMenuForceContrast(NULL);
}

/* The text of a disabled row can't be read on the highlight: it has a frame, by the pointer and by the keyboard */
static void check_disabled_result(void) {
    NSMutableArray<_CRModernMenuRow *> *rows = [NSMutableArray array];
    for (int i = 0; i < 2; i++) {
        [rows addObject:[_CRModernMenuRow rowWithResult:@"HHHH" titleStart:0 boldRanges:@[] shortcut:nil opensSubmenu:NO enabled:NO]];
    }
    _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc] initWithRows:rows options:kContrast];
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:layout level:0];
    for (int focused = 0; focused < 2; focused++) {
        view.highlightedRow = focused ? -1 : 0;
        view.focusedRow = focused ? 0 : -1;
        Shot shot = shot_of(view, 2);
        NSRect highlight = [layout highlightOfRow:0];
        double x = NSMidX(highlight), y = NSMinY(highlight);
        ASSERT_PIXEL(menu_pixel(shot, view, x, y - 1), BACKGROUND, 0);
        ASSERT_PIXEL(menu_pixel(shot, view, x, y + 1.5), TEXT, 0);
        ASSERT_PIXEL(menu_pixel(shot, view, x, y + 2), BACKGROUND, 0);
        ASSERT_PIXEL(menu_pixel(shot, view, x, NSMidY(highlight)), BACKGROUND, 0);
        ASSERT_HAS(shot, NSMakeRect(layout.titleX, y + 2, 40, 18), DISABLED);
        free(shot.pixels);
    }
}

static void test_contrast_disabled_result(void) {
    force_contrast(kDistinct);
    check_disabled_result();
    _CRModernMenuForceContrast(NULL);
}

static void check_contrast_bar(void) {
    NSMenu *menu = main_menu();
    [menu itemAtIndex:2].enabled = NO;
    menu.autoenablesItems = NO;
    _CRModernMenuBarLayout *layout = [[_CRModernMenuBarLayout alloc] initWithMenu:menu width:400 askDelegate:NO];
    _CRModernMenuBarView *bar = [[_CRModernMenuBarView alloc] initWithBarLayout:layout];
    static const uint32_t fill[3] = { HIGHLIGHT, BACKGROUND, BACKGROUND }, text[3] = { HIGHLIGHT_TEXT, TEXT, DISABLED };
    for (int state = 0; state < 4; state++) {
        bar.highlightedItem = state == 0 || state == 3 ? 0 : -1;
        bar.pressed = state == 3;
        bar.openItem = state == 1 ? 0 : -1;
        bar.resultItem = state == 2 ? 0 : -1;
        bar.focusedItem = 1;
        Shot shot = shot_of(bar, 2);
        for (NSUInteger i = 0; i < 3; i++) {
            NSRect frame = layout.items[i].frame;
            ASSERT_PIXEL(pixel(shot, (int)(NSMinX(frame) * 2) + 10, 32), fill[i], 0);
            ASSERT_HAS(shot, NSInsetRect(frame, 8, 5), text[i]);
        }
        ASSERT_PIXEL(pixel(shot, (int)(NSMidX(layout.items[1].frame) * 2), 0), DETAIL, 0);
        ASSERT_PIXEL(pixel(shot, 700, 32), BACKGROUND, 0);
        free(shot.pixels);
    }
}

static void test_contrast_colours_of_the_bar(void) {
    force_contrast(kDistinct);
    check_contrast_bar();
    _CRModernMenuForceContrast(NULL);
}

@interface CRMarkerTestView : NSView
@end
@implementation CRMarkerTestView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)rect { (void)rect; _CRModernMenuDrawMarker(); }
@end

static void check_contrast_search(void) {
    _CRModernMenuSearchBar *bar = [[_CRModernMenuSearchBar alloc] initWithFrame:NSMakeRect(0, 0, 300, 40)];
    for (int typed = 0; typed < 2; typed++) {
        if (typed) bar.field.stringValue = @"x";
        Shot shot = shot_of(bar, 2);
        ASSERT_PIXEL(pixel(shot, 300, 20), FIELD, 0);
        ASSERT_PIXEL(pixel(shot, 300, 14), FIELD_TEXT, 1);   /* the border, a point all around */
        ASSERT_PIXEL(pixel(shot, 300, 65), FIELD_TEXT, 1);
        ASSERT_PIXEL(pixel(shot, 300, 17), FIELD, 0);
        ASSERT_PIXEL(pixel(shot, 9, 40), FIELD_TEXT, 16);
        ASSERT_PIXEL(pixel(shot, 590, 40), FIELD_TEXT, 16);
        ASSERT_EQ(pixel(shot, 10, 16) >> 24, 0);             /* round ends */
        ASSERT_EQ(pixel(shot, 589, 63) >> 24, 0);
        ASSERT_HAS(shot, NSMakeRect(15, 12, 16, 16), FIELD_TEXT); /* the lens */
        if (typed) ASSERT_HAS(shot, bar.clearButtonRect, FIELD_TEXT);
        else ASSERT_HAS(shot, NSMakeRect(39, 10, 60, 20), DISABLED);
        free(shot.pixels);
    }
    NSColor *text = bar.field.textColor;
    ASSERT_DOUBLE_EQ(text.greenComponent, 0x90 / 255.0, 0.01);
    ASSERT_DOUBLE_EQ(text.blueComponent, 1, 0.01);

    CRMarkerTestView *marker = [[CRMarkerTestView alloc] initWithFrame:NSMakeRect(0, 0, CR_TEST_ARROW_WIDTH, CR_TEST_ARROW_HEIGHT)];
    Shot shot = shot_of(marker, 2);
    for (int x = 0; x <= 26; x += 26) { /* both arrowheads */
        ASSERT_PIXEL(pixel(shot, x + 8, CR_TEST_ARROW_HEIGHT), HIGHLIGHT, 0);
        ASSERT_PIXEL(pixel(shot, x + 1, CR_TEST_ARROW_HEIGHT), BACKGROUND, 1);
        ASSERT_PIXEL(pixel(shot, x + 3, CR_TEST_ARROW_HEIGHT), DETAIL, 1);
    }
    free(shot.pixels);
}

static uint32_t with_white(uint32_t color, double part) {
    uint32_t result = 0xFF000000u;
    for (int shift = 0; shift <= 16; shift += 8) {
        double c = (color >> shift) & 255;
        result |= (uint32_t)lround(c + (255 - c) * part) << shift;
    }
    return result;
}

static void test_colours_of_the_arrow(void) {
    [NSApplication sharedApplication];
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [[NSColor controlAccentColor] getRed:&r green:&g blue:&b alpha:&a];
    uint32_t accent = 0xFF000000u | (uint32_t)lround(r * 255) << 16 | (uint32_t)lround(g * 255) << 8 | (uint32_t)lround(b * 255);
    CRMarkerTestView *marker = [[CRMarkerTestView alloc] initWithFrame:NSMakeRect(0, 0, CR_TEST_ARROW_WIDTH, CR_TEST_ARROW_HEIGHT)];
    Shot shot = shot_of(marker, 2);
    ASSERT_PIXEL(pixel(shot, 8, CR_TEST_ARROW_HEIGHT), accent, 1);
    ASSERT_PIXEL(pixel(shot, 26 + 8, CR_TEST_ARROW_HEIGHT), with_white(accent, 0.45), 2);
    ASSERT_PIXEL(pixel(shot, 1, CR_TEST_ARROW_HEIGHT), 0xFFFFFFFFu, 1);
    ASSERT_PIXEL(pixel(shot, 26 + 1, CR_TEST_ARROW_HEIGHT), 0xFFFFFFFFu, 1);
    ASSERT_EQ(pixel(shot, 22, CR_TEST_ARROW_HEIGHT) >> 24, 0); /* between them */
    free(shot.pixels);
}

/* How often the polygon goes around the point */
static int windings(NSArray<NSValue *> *corners, NSPoint p) {
    int count = 0;
    for (NSUInteger i = 0; i < corners.count; i++) {
        NSPoint a = corners[i].pointValue, b = corners[(i + 1) % corners.count].pointValue;
        if ((a.y <= p.y) == (b.y <= p.y)) continue;
        if (a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y) > p.x) count += b.y > a.y ? 1 : -1;
    }
    return count;
}

/* Without transparency the window is cut to the outline: nothing which is drawn may be missing, and nothing else be there */
static void test_the_outline_of_the_arrow_is_what_is_drawn(void) {
    [NSApplication sharedApplication];
    CRMarkerTestView *marker = [[CRMarkerTestView alloc] initWithFrame:NSMakeRect(0, 0, CR_TEST_ARROW_WIDTH, CR_TEST_ARROW_HEIGHT)];
    NSArray<NSValue *> *outline = _CRModernMenuMarkerOutline();
    Shot shot = shot_of(marker, 1);
    int inside = 0;
    for (int y = 0; y < CR_TEST_ARROW_HEIGHT; y++) {
        for (int x = 0; x < CR_TEST_ARROW_WIDTH; x++) {
            uint32_t alpha = pixel(shot, x, y) >> 24;
            BOOL there = windings(outline, NSMakePoint(x + 0.5, y + 0.52)) != 0; /* (not on the line which joins the arrowheads) */
            inside += there;
            if (there ? alpha < 64 : alpha > 191) fprintf(stderr, "  %d, %d: %s, alpha %u\n", x, y, there ? "in" : "out", alpha);
            ASSERT_TRUE(there ? alpha >= 64 : alpha <= 191);
        }
    }
    ASSERT_TRUE(inside > 300 && inside < 550);
    free(shot.pixels);
}

static void test_contrast_colours_of_the_search(void) {
    force_contrast(kDistinct);
    check_contrast_search();
    _CRModernMenuForceContrast(NULL);
}

/* The four contrast themes of Windows 11, in the order of Contrast */
static const Contrast kWindowsThemes[] = {
    { { 0x202020, 0xFFFFFF, 0xFFFFFF, 0xA6A6A6, 0xFFFFFF, 0x8EE3F0, 0x263B50, 0x202020, 0xFFFFFF } },
    { { 0xFFFAEF, 0x202020, 0x3D3D3D, 0x676767, 0x3D3D3D, 0x903909, 0xFFF5E3, 0xFFFAEF, 0x202020 } },
    { { 0x2D3236, 0xB6F6F0, 0xFFFFFF, 0xA6A6A6, 0xFFFFFF, 0xA1BFDE, 0x212D3B, 0x2D3236, 0xB6F6F0 } },
    { { 0x000000, 0xFFEE32, 0xFFFFFF, 0xA6A6A6, 0xFFFFFF, 0xD6B4FD, 0x2B2B2B, 0x000000, 0xFFEE32 } },
};

static void check_readable(void) {
    for (size_t t = 0; t < sizeof(kWindowsThemes) / sizeof(kWindowsThemes[0]); t++) {
        force_contrast(kWindowsThemes[t]);
        for (int dark = 0; dark < 2; dark++) {
            const _CRModernMenuColors *c = _CRModernMenuColorsFor(dark);
            const uint32_t pairs[][2] = {
                { c->text, c->menuBackground }, { c->secondary, c->menuBackground }, { c->symbol, c->menuBackground },
                { c->disabled, c->menuBackground }, { c->highlightText, c->highlight }, { c->highlightSecondary, c->highlight },
                { c->highlightText, c->pressed }, { c->text, c->barBackground }, { c->disabled, c->barBackground },
                { c->highlightText, c->openBarItem }, { c->keyText, c->keyBackground }, { c->fieldText, c->fieldBackground },
                { c->fieldPlaceholder, c->fieldBackground }, { c->fieldSymbol, c->fieldBackground },
                { c->border, c->menuBackground }, { c->separator, c->menuBackground }, { c->focusOuter, c->focusInner },
                { c->markerBorder, c->menuBackground }, { c->rowHighlightText, c->rowHighlight },
                { c->rowHighlight, c->menuBackground },
                { c->highlight, c->menuBackground }, { c->fieldBorder, c->fieldBackground },
            };
            for (size_t i = 0; i < sizeof(pairs) / sizeof(pairs[0]); i++) {
                ASSERT_EQ(pairs[i][0] >> 24, 255);
                double ratio = contrast(pairs[i][0], pairs[i][1]);
                if (ratio < 4.5) fprintf(stderr, "  theme %d, pair %d: %.2f\n", (int)t, (int)i, ratio);
                ASSERT_TRUE(ratio >= 4.5);
            }
        }
    }
}

static void test_contrast_is_readable(void) {
    check_readable();
    _CRModernMenuForceContrast(NULL);
}

/* The best contrast to a colour which the lines of the arrow have, in a part at its edge */
static double seen_on(Shot shot, NSRect part, uint32_t below) {
    double best = 0;
    for (int y = (int)(NSMinY(part) * shot.scale); y < (int)(NSMaxY(part) * shot.scale); y++) {
        for (int x = (int)(NSMinX(part) * shot.scale); x < (int)(NSMaxX(part) * shot.scale); x++) {
            uint32_t p = pixel(shot, x, y);
            if (p >> 24 == 255) best = MAX(best, contrast(p, below));
        }
    }
    return best;
}

/* The tip lies on a chosen row or on the background of the menu, the rest beside it: it has to be seen on both */
static void check_arrow_is_seen(void) {
    static const Contrast swapped[] = { /* the chosen row has the colours of the text, the other way round */
        { { 0xFDFDFC, 0x272C2E, 0x272C2E, 0x929595, 0x877B6E, 0x272C2E, 0xFDFDFC, 0xFFFFFF, 0x000000 } },
        { { 0x303030, 0xF3F3F1, 0xF3F3F1, 0x919190, 0xF3F3F1, 0xF3F3F1, 0x303030, 0x2D2D2D, 0xFFFFFF } },
    };
    const NSRect tip = NSMakeRect(0, 10, 9, 8), end = NSMakeRect(8, 0, 8, 10), second = NSMakeRect(13, 10, 9, 8);
    const NSRect parts[] = { tip, end, second };
    CRMarkerTestView *marker = [[CRMarkerTestView alloc] initWithFrame:NSMakeRect(0, 0, CR_TEST_ARROW_WIDTH, CR_TEST_ARROW_HEIGHT)];
    const int themes = sizeof(kWindowsThemes) / sizeof(kWindowsThemes[0]);
    for (int t = 0; t < themes + 2; t++) {
        const Contrast theme = t < themes ? kWindowsThemes[t] : swapped[t - themes];
        force_contrast(theme);
        for (int scale = 1; scale <= 2; scale++) {
            Shot shot = shot_of(marker, scale);
            for (int i = 0; i < 3; i++) {
                double background = seen_on(shot, parts[i], 0xFF000000u | theme.c[0]);
                double chosen = seen_on(shot, parts[i], 0xFF000000u | theme.c[5]);
                if (background < 3 || chosen < 3) {
                    fprintf(stderr, "  theme %d, scale %d, part %d: %.2f on the background, %.2f on a chosen row\n", t, scale, i,
                            background, chosen);
                }
                ASSERT_TRUE(background >= 3 && chosen >= 3);
            }
            free(shot.pixels);
        }
    }
}

static void test_contrast_arrow_is_seen(void) {
    check_arrow_is_seen();
    _CRModernMenuForceContrast(NULL);
}

void run_modern_layout_tests(void) {
    RUN_TEST(test_places_of_the_menus_of_a_result);
    RUN_TEST(test_place_of_a_high_submenu_of_a_result);
    RUN_TEST(test_the_arrow_of_a_result);
    RUN_TEST(test_colours_of_the_arrow);
    RUN_TEST(test_the_outline_of_the_arrow_is_what_is_drawn);
    RUN_TEST(test_heights_of_the_file_menu);
    RUN_TEST(test_heights_of_a_menu_without_shortcuts);
    RUN_TEST(test_columns);
    RUN_TEST(test_the_width_has_limits);
    RUN_TEST(test_rows_follow_the_menu);
    RUN_TEST(test_texts_of_shortcuts);
    RUN_TEST(test_the_shortcut_of_the_search_is_not_shown);
    RUN_TEST(test_rows_which_are_not_from_the_menu);
    RUN_TEST(test_visibility_of_the_image);
    RUN_TEST(test_view_of_an_item);
    RUN_TEST(test_row_at_a_point);
    RUN_TEST(test_next_and_previous_row);
    RUN_TEST(test_a_menu_higher_than_the_room_scrolls);
    RUN_TEST(test_the_first_row_shows_what_is_above_it);
    RUN_TEST(test_items_of_the_bar);
    RUN_TEST(test_items_which_do_not_fit_are_in_a_menu);
    RUN_TEST(test_the_curve);
    RUN_TEST(test_room_for_the_shadow);
    RUN_TEST(test_pixels_light);
    RUN_TEST(test_pixels_light_twice_as_large);
    RUN_TEST(test_pixels_dark);
    RUN_TEST(test_pixels_dark_twice_as_large);
    RUN_TEST(test_lines_are_sharp_between_the_scales);
    RUN_TEST(test_the_plain_style_is_opaque);
    RUN_TEST(test_a_moving_highlight_draws_two_rows);
    RUN_TEST(test_open_focused_and_disabled_rows);
    RUN_TEST(test_the_row_of_an_open_submenu_is_not_lit_beside_another);
    RUN_TEST(test_the_keyboard_and_the_pointer_choose_alike);
    RUN_TEST(test_an_inactive_row_has_the_colours_of_an_inactive_selection);
    RUN_TEST(test_a_disabled_result_is_chosen_in_grey);
    RUN_TEST(test_access_keys_are_left_of_the_rows);
    RUN_TEST(test_a_menu_which_opens);
    RUN_TEST(test_a_scrolled_menu);
    RUN_TEST(test_lines_and_ends_of_texts);
    RUN_TEST(test_long_titles_are_cut);
    RUN_TEST(test_template_icons_have_the_colour_of_the_text);
    RUN_TEST(test_icons_on_highlighted_and_disabled_rows);
    RUN_TEST(test_a_small_font);
    RUN_TEST(test_a_large_font);
    RUN_TEST(test_a_tiny_font_has_limits);
    RUN_TEST(test_the_default_font_changes_nothing);
    RUN_TEST(test_the_bar_has_no_font_of_its_own);
    RUN_TEST(test_the_font_of_the_bar_is_that_of_the_menus);
    RUN_TEST(test_pixels_of_other_sizes);
    RUN_TEST(test_the_glyphs_are_as_strong_at_every_scale);
    RUN_TEST(test_pixels_of_the_bar);
    RUN_TEST(test_long_results_are_cut);
    RUN_TEST(test_a_result_can_be_chosen_when_disabled);
    RUN_TEST(test_a_result_has_the_width_of_its_row);
    RUN_TEST(test_bold_parts_are_not_too_near);
    RUN_TEST(test_contrast_has_a_wider_border);
    RUN_TEST(test_contrast_colours_of_a_menu);
    RUN_TEST(test_contrast_disabled_result);
    RUN_TEST(test_contrast_colours_of_the_bar);
    RUN_TEST(test_contrast_colours_of_the_search);
    RUN_TEST(test_contrast_is_readable);
    RUN_TEST(test_contrast_arrow_is_seen);
    RUN_TEST(test_pictures);
    RUN_TEST(test_pictures_of_sizes);
}
