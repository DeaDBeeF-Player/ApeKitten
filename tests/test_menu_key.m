/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The context menu by keyboard: Shift+F10 and the Menu key open the menu of the focused view, at the place which the view
 * names (its selection), or at the edge of what shows if that is scrolled out of view. Views, tables and outlines, both
 * kinds of menus, the selection and the focus afterwards, who has the key before (key equivalents, event monitors, the
 * view's own keyDown:), and that a text has one menu and not two. Suite "menukey", on Windows "menu_key".
 *
 * A menu runs its loop until it is closed, so the user of a test acts from the main loop.
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "test_harness.h"
#include "menu_events.h"
#import "../ApeKitten/AppKit/_CRAppKitInternal.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuController.h"
#import "../ApeKitten/AppKit/backend/_crb_app.h"
#include <math.h>
#include <unistd.h>

#define SHIFT NSEventModifierFlagShift

static NSMutableArray<NSString *> *g_told;

/* --- The program --- */

@interface CRMenuKeyTarget : NSObject <NSMenuDelegate>
@property (nonatomic, weak) NSTableView *table; /* whose clicked row is noted when the menu is updated */
@end
@implementation CRMenuKeyTarget
- (void)act:(NSMenuItem *)sender { [g_told addObject:[@"do " stringByAppendingString:sender.title]]; }
- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (self.table) [g_told addObject:[NSString stringWithFormat:@"clicked %d", (int)self.table.clickedRow]];
}
- (void)menuWillOpen:(NSMenu *)menu { [g_told addObject:[@"open " stringByAppendingString:menu.title]]; }
- (void)menuDidClose:(NSMenu *)menu { [g_told addObject:[@"close " stringByAppendingString:menu.title]]; }
@end

/* A view which shows a selection of its own */
@interface CRMenuKeyView : NSView
@property (nonatomic) NSRect selectionAnchorRect;
@property (nonatomic, strong) NSEvent *asked; /* the event of the last menuForEvent: */
@property (nonatomic) BOOL usesKeys;
@end
@implementation CRMenuKeyView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (NSMenu *)menuForEvent:(NSEvent *)event {
    self.asked = event;
    return [super menuForEvent:event];
}
- (void)keyDown:(NSEvent *)event {
    if (self.usesKeys) [g_told addObject:@"key"];
    else [super keyDown:event];
}
@end

/* A view which names no place */
@interface CRMenuKeyPlainView : NSView
@end
@implementation CRMenuKeyPlainView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
@end

@interface CRMenuKeyRows : NSObject <NSTableViewDataSource, NSOutlineViewDataSource>
@end
@implementation CRMenuKeyRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return 60; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [NSString stringWithFormat:@"Row %d", (int)row];
}
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item { return item ? 0 : 60; }
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item { return NO; }
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item { return @(index); }
- (id)outlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item {
    return [item description];
}
@end

static NSTimeInterval test_clock(void) { return 100.0; }

static NSMenuItem *add(NSMenu *menu, NSString *title, id target) {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(act:) keyEquivalent:@""];
    item.target = target;
    return item;
}

static NSMenu *make_menu(NSString *title, id target) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    menu.delegate = target;
    add(menu, @"One", target);
    add(menu, @"Two", target);
    return menu;
}

typedef struct {
    NSWindow *window; /* the menu of its content view: Around */
    CRMenuKeyTarget *target;
    CRMenuKeyRows *rows;
} Program;

static Program make_program(BOOL modern) {
    render_prepare_colours();
    g_told = [NSMutableArray array];
    _CRModernMenuResetForTests(modern ? -1 : 0);
    CRSetModernMenusEnabled(YES);
    _CRModernMenuClock = test_clock;
    Program p;
    p.target = [[CRMenuKeyTarget alloc] init];
    p.rows = [[CRMenuKeyRows alloc] init];
    p.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 300)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    p.window.releasedWhenClosed = NO;
    p.window.contentView = [[CRMenuKeyPlainView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    p.window.contentView.menu = make_menu(@"Around", p.target);
    return p;
}

static void show_program(Program p, NSView *focused) {
    render_make_key(p.window);
    [p.window makeFirstResponder:focused];
#ifdef _WIN32
    /* room for a menu above and below */
    SetWindowPos(_cr_win32_window_hwnd(p.window), NULL, 200, 120, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
#endif
    menu_pump();
    [g_told removeAllObjects];
}

static void end_program(Program p) {
    [[_CRPopupSession currentSession] end];
    [p.window close];
    NSApp.mainMenu = nil;
    menu_pump();
    _CRModernMenuClock = NULL;
    _CRModernMenuResetForTests(-1);
}

static BOOL logged(NSArray<NSString *> *wanted) {
    BOOL same = [g_told isEqual:wanted];
    if (!same) fprintf(stderr, "  got: %s\n", [g_told componentsJoinedByString:@", "].UTF8String);
    [g_told removeAllObjects];
    return same;
}

static CRMenuKeyView *add_view(Program p, NSRect anchor) {
    CRMenuKeyView *view = [[CRMenuKeyView alloc] initWithFrame:NSMakeRect(20, 20, 300, 200)];
    view.selectionAnchorRect = anchor;
    view.menu = make_menu(@"View", p.target);
    [p.window.contentView addSubview:view];
    return view;
}

static NSTableView *add_table(Program p, Class class) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 20, 300, 200)];
    NSTableView *table = [[class alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    column.width = 200;
    column.title = @"Column";
    [table addTableColumn:column];
    table.allowsMultipleSelection = YES;
    if ([table isKindOfClass:[NSOutlineView class]]) ((NSOutlineView *)table).dataSource = p.rows;
    else table.dataSource = p.rows;
    table.menu = make_menu(@"Table", p.target);
    scroll.documentView = table;
    scroll.hasVerticalScroller = YES;
    [p.window.contentView addSubview:scroll];
    p.target.table = table;
    [table reloadData];
    return table;
}

#ifdef HAS_POPUPS

/* --- What is open --- */

static _CRModernMenuView *open_menu(void) {
    return (_CRModernMenuView *)[_CRPopupSession currentSession].popups.firstObject.contentView;
}

static NSRect on_screen(NSView *view, NSRect rect) {
    int x = 0, y = 0;
#ifdef _WIN32
    int dx = 0, dy = 0;
    window_origin(view.window, &x, &y);
    _cr_win32_view_origin(_cr_win32_view([view _peer]), &dx, &dy);
#else
    GtkWidget *w = [view _gtkWidget], *top = gtk_widget_get_toplevel(w);
    double dx = 0, dy = 0;
    gdk_window_get_origin(gtk_widget_get_window(top), &x, &y);
    _cr_gtk_translate_point(w, top, 0, 0, &dx, &dy);
#endif
    return NSMakeRect(x + dx + rect.origin.x, y + dy + rect.origin.y, rect.size.width, rect.size.height);
}

#ifdef _WIN32
static BOOL native_menu(void) {
    GUITHREADINFO info = { .cbSize = sizeof(info) };
    if (GetGUIThreadInfo(GetCurrentThreadId(), &info) && info.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE)) return YES;
    HWND menu = FindWindowW(L"#32768", NULL);
    return menu && IsWindowVisible(menu);
}

static void close_native_menu(void) { EndMenu(); }

/* The top left corner of the system's menu; NO: its window is not there */
static BOOL native_menu_origin(NSPoint *at) {
    HWND menu = FindWindowW(L"#32768", NULL);
    RECT r;
    if (!menu || !IsWindowVisible(menu) || !GetWindowRect(menu, &r)) return NO;
    *at = NSMakePoint(r.left, r.top);
    return YES;
}
#else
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

static void close_native_menu(void) {
    GtkWidget *menu = native_menu();
    if (menu) gtk_menu_shell_deactivate(GTK_MENU_SHELL(menu));
}

static BOOL native_menu_origin(NSPoint *at) {
    GtkWidget *menu = native_menu();
    if (!menu) return NO;
    int x = 0, y = 0;
    gdk_window_get_origin(gtk_widget_get_window(gtk_widget_get_toplevel(menu)), &x, &y);
    *at = NSMakePoint(x, y);
    return YES;
}
#endif

/* --- The user --- */

static int g_round; /* of user(), which no_more_acts() ends */

static void user_waits(void (^acts)(void), int round, int tries) {
    _crb_app_perform_when_idle(^{
        if (round != g_round) return;
        /* (the menu of a text opens a moment after the key) */
        if (![_CRPopupSession currentSession] && !native_menu() && tries > 0) {
            usleep(2000);
            user_waits(acts, round, tries - 1);
            return;
        }
        acts();
        [[_CRPopupSession currentSession] end];
        close_native_menu();
    });
}

/* What the user does once a menu is open. One which is still open after that is closed: the test fails then, but does not
   hang. */
static void user(void (^acts)(void)) { user_waits([acts copy], ++g_round, 50); }

/* After the key and what came of it: if no menu opened, nothing is done to a later one */
static void no_more_acts(void) {
    menu_pump();
    g_round++;
}

static const struct { int key; NSEventModifierFlags flags; } g_keys[] = { { UserKeyF10, SHIFT }, { UserKeyMenu, 0 } };

/* Presses one of the two keys and closes with Escape what opens: where the modern menu was, and the title of its first
   row with the focus frame, nil if none has it */
static NSRect open_and_close(NSWindow *window, int which, NSString **focused) {
    __block NSRect shown = NSZeroRect;
    __block NSString *title = nil;
    user(^{
        _CRModernMenuView *view = open_menu();
        if (!view) return;
        shown = on_screen(view, view.menuRect);
        NSInteger row = view.focusedRow;
        if (row >= 0) title = view.menuLayout.rows[(NSUInteger)row].title;
        user_key(window, UserKeyEscape, 0);
    });
    user_key(window, g_keys[which].key, g_keys[which].flags);
    no_more_acts();
    if (focused) *focused = title;
    return shown;
}

/* --- Views --- */

static void test_menu_key_opens_the_menu_below_the_selection(void) {
    for (int which = 0; which < 2; which++) {
        Program p = make_program(YES);
        NSRect anchor = NSMakeRect(30, 60, 100, 20);
        CRMenuKeyView *view = add_view(p, anchor);
        show_program(p, view);
        NSString *focused = nil;
        NSRect shown = open_and_close(p.window, which, &focused), place = on_screen(view, anchor);
        ASSERT_TRUE(logged(@[ @"open View", @"close View" ])); /* one menu, once */
        ASSERT_STR_EQ(focused.UTF8String ?: "none", "One");
        ASSERT_DOUBLE_EQ(NSMinX(shown), NSMinX(place), 2);
        ASSERT_DOUBLE_EQ(NSMinY(shown), NSMaxY(place), 6);
        /* the view is asked as for a secondary click in the middle of the selection */
        ASSERT_EQ((int)view.asked.type, (int)NSEventTypeRightMouseDown);
        ASSERT_EQ((int)view.asked.buttonNumber, 1);
        ASSERT_TRUE(view.asked.window == p.window);
        NSPoint at = [view convertPoint:view.asked.locationInWindow fromView:nil];
        ASSERT_DOUBLE_EQ(at.x, 80, 1);
        ASSERT_DOUBLE_EQ(at.y, 70, 1);
        ASSERT_TRUE(p.window.firstResponder == view);
        end_program(p);
    }
}

static void test_menu_key_the_arrows_and_return_choose(void) {
    Program p = make_program(YES);
    CRMenuKeyView *view = add_view(p, NSMakeRect(30, 60, 100, 20));
    show_program(p, view);
    user(^{
        user_key(p.window, UserKeyDown, 0);
        user_key(p.window, UserKeyReturn, 0);
    });
    user_key(p.window, UserKeyMenu, 0);
    no_more_acts();
    ASSERT_TRUE(logged(@[ @"open View", @"close View", @"do Two" ]));
    ASSERT_TRUE(p.window.firstResponder == view);
    end_program(p);
}

/* No place of its own: below the view. No menu, or no selection: the view around it is asked. */
static void test_menu_key_of_views_without_a_selection_or_a_menu(void) {
    Program p = make_program(YES);
    CRMenuKeyPlainView *plain = [[CRMenuKeyPlainView alloc] initWithFrame:NSMakeRect(20, 20, 200, 60)];
    plain.menu = make_menu(@"Plain", p.target);
    [p.window.contentView addSubview:plain];
    CRMenuKeyView *view = add_view(p, NSMakeRect(INFINITY, INFINITY, 0, 0)); /* (NSRect's null rectangle) */
    show_program(p, plain);
    NSRect shown = open_and_close(p.window, 0, NULL), place = on_screen(plain, plain.bounds);
    ASSERT_TRUE(logged(@[ @"open Plain", @"close Plain" ]));
    ASSERT_DOUBLE_EQ(NSMinX(shown), NSMinX(place), 2);
    ASSERT_DOUBLE_EQ(NSMinY(shown), NSMaxY(place), 6);

    [p.window makeFirstResponder:view];
    open_and_close(p.window, 0, NULL);
    ASSERT_TRUE(logged(@[ @"open Around", @"close Around" ]));
    ASSERT_TRUE(view.asked == nil);
    view.selectionAnchorRect = NSMakeRect(0, 0, 10, 10);
    view.menu = nil;
    open_and_close(p.window, 0, NULL);
    ASSERT_TRUE(logged(@[ @"open Around", @"close Around" ]));
    ASSERT_TRUE(p.window.firstResponder == view);

    p.window.contentView.menu = nil;
    open_and_close(p.window, 0, NULL);
    ASSERT_TRUE(logged(@[]));
    end_program(p);
}

/* The list of a pop-up button is not its context menu */
static void test_menu_key_of_a_popup_button(void) {
    Program p = make_program(YES);
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, 20, 200, 26) pullsDown:NO];
    [popup addItemsWithTitles:@[ @"Red", @"Green" ]];
    popup.menu.title = @"List";
    popup.menu.delegate = p.target;
    [p.window.contentView addSubview:popup];
    show_program(p, popup);
    ASSERT_TRUE(p.window.firstResponder == popup);
    open_and_close(p.window, 0, NULL);
    ASSERT_TRUE(logged(@[ @"open Around", @"close Around" ]));
    end_program(p);
}

/* The selection is above or below what the scroll view shows: the menu opens at that edge */
static void test_menu_key_with_the_selection_scrolled_out(void) {
    Program p = make_program(YES);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 20, 200, 100)];
    CRMenuKeyView *view = [[CRMenuKeyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 1000)];
    view.menu = make_menu(@"View", p.target);
    scroll.documentView = view;
    [p.window.contentView addSubview:scroll];
    show_program(p, view);
    [view scrollPoint:NSMakePoint(0, 400)];
    menu_pump();
    NSRect visible = on_screen(scroll, scroll.bounds);

    view.selectionAnchorRect = NSMakeRect(0, 100, 200, 20);
    NSRect shown = open_and_close(p.window, 0, NULL);
    ASSERT_DOUBLE_EQ(NSMinY(shown), NSMinY(visible), 6);
    /* (the view is told the true place) */
    ASSERT_DOUBLE_EQ([view convertPoint:view.asked.locationInWindow fromView:nil].y, 110, 1);
    view.selectionAnchorRect = NSMakeRect(0, 900, 200, 20);
    shown = open_and_close(p.window, 0, NULL);
    ASSERT_DOUBLE_EQ(NSMinY(shown), NSMaxY(visible), 6);
    /* partly out of view: below what shows of it */
    view.selectionAnchorRect = NSMakeRect(0, 490, 200, 20);
    shown = open_and_close(p.window, 0, NULL);
    ASSERT_DOUBLE_EQ(NSMinY(shown), NSMaxY(visible), 6);
    ASSERT_TRUE(logged(@[ @"open View", @"close View", @"open View", @"close View", @"open View", @"close View" ]));
    end_program(p);
}

/* --- Tables --- */

static void check_table(Class class) {
    Program p = make_program(YES);
    NSTableView *table = add_table(p, class);
    show_program(p, table);
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 3)];
    [table selectRowIndexes:rows byExtendingSelection:NO];
    menu_pump();
    NSInteger row = table.selectedRow;
    for (int which = 0; which < 2; which++) {
        NSString *focused = nil;
        NSRect shown = open_and_close(p.window, which, &focused), place = on_screen(table, [table rectOfRow:row]);
        ASSERT_TRUE(logged(@[ [NSString stringWithFormat:@"clicked %d", (int)row], @"open Table", @"close Table" ]));
        ASSERT_STR_EQ(focused.UTF8String ?: "none", "One");
        ASSERT_DOUBLE_EQ(NSMinY(shown), NSMaxY(place), 6);
        ASSERT_TRUE([table.selectedRowIndexes isEqualToIndexSet:rows]);
        ASSERT_EQ((int)table.clickedRow, -1);
        ASSERT_TRUE(p.window.firstResponder == table);
    }

    /* scrolled out of view: below the header, and below the list; the clicked row is still the selected one */
    [table scrollRowToVisible:59];
    menu_pump();
    NSScrollView *scroll = table.enclosingScrollView;
    NSRect visible = on_screen(scroll, scroll.bounds);
    CGFloat header = table.headerView ? table.headerView.frame.size.height : 0;
    NSRect shown = open_and_close(p.window, 0, NULL);
    ASSERT_DOUBLE_EQ(NSMinY(shown), NSMinY(visible) + header, 6);
    ASSERT_TRUE(logged(@[ [NSString stringWithFormat:@"clicked %d", (int)row], @"open Table", @"close Table" ]));
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:59] byExtendingSelection:NO];
    [table scrollRowToVisible:0];
    menu_pump();
    shown = open_and_close(p.window, 0, NULL);
    ASSERT_DOUBLE_EQ(NSMinY(shown), NSMaxY(visible), 6);
    ASSERT_TRUE(logged(@[ @"clicked 59", @"open Table", @"close Table" ]));

    /* nothing is selected: as in AppKit the menu is that of the view around */
    [table deselectAll:nil];
    open_and_close(p.window, 0, NULL);
    ASSERT_TRUE(logged(@[ @"clicked -1", @"open Around", @"close Around" ]));
    end_program(p);
}

static void test_menu_key_of_a_table(void) { check_table([NSTableView class]); }
static void test_menu_key_of_an_outline(void) { check_table([NSOutlineView class]); }

/* --- Who has the key before --- */

static void test_menu_key_a_shortcut_of_the_program_wins(void) {
    Program p = make_program(YES);
    CRMenuKeyView *view = add_view(p, NSMakeRect(30, 60, 100, 20));
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *file = [main addItemWithTitle:@"File" action:NULL keyEquivalent:@""];
    file.submenu = [[NSMenu alloc] initWithTitle:@"File"];
    NSMenuItem *item = add(file.submenu, @"Command", p.target);
    NSApp.mainMenu = main;
    show_program(p, view);
    const unichar characters[2] = { NSF10FunctionKey, 0xF735 };
    for (int which = 0; which < 2; which++) {
        item.keyEquivalent = [NSString stringWithCharacters:&characters[which] length:1];
        item.keyEquivalentModifierMask = g_keys[which].flags;
        open_and_close(p.window, which, NULL);
        ASSERT_TRUE(logged(@[ @"do Command" ]));
        /* the other key still opens the menu, and this one again once the item has lost it */
        open_and_close(p.window, 1 - which, NULL);
        ASSERT_TRUE(logged(@[ @"open View", @"close View" ]));
        item.keyEquivalent = @"";
        open_and_close(p.window, which, NULL);
        ASSERT_TRUE(logged(@[ @"open View", @"close View" ]));
    }
    end_program(p);
}

static void test_menu_key_an_event_monitor_and_key_down_win(void) {
    Program p = make_program(YES);
    CRMenuKeyView *view = add_view(p, NSMakeRect(30, 60, 100, 20));
    show_program(p, view);
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        (void)event;
        [g_told addObject:@"monitor"];
        return nil;
    }];
    open_and_close(p.window, 0, NULL);
    [NSEvent removeMonitor:monitor];
    ASSERT_TRUE(logged(@[ @"monitor" ]));
    view.usesKeys = YES;
    open_and_close(p.window, 0, NULL);
    ASSERT_TRUE(logged(@[ @"key" ]));
    view.usesKeys = NO;
    open_and_close(p.window, 0, NULL);
    ASSERT_TRUE(logged(@[ @"open View", @"close View" ]));
    end_program(p);
}

/* Other modifiers, and F10 alone, are other keys */
static void test_menu_key_other_modifiers(void) {
    Program p = make_program(YES);
    CRMenuKeyView *view = add_view(p, NSMakeRect(30, 60, 100, 20));
    show_program(p, view);
    user_key(p.window, UserKeyF10, 0);
    user_key(p.window, UserKeyF10, SHIFT | NSEventModifierFlagControl);
    user_key(p.window, UserKeyMenu, NSEventModifierFlagControl);
    menu_pump();
    ASSERT_TRUE(logged(@[]));
    end_program(p);
}

/* --- Texts --- */

/* Windows asks a text for its menu when the Menu key is released. Wine does that for Shift+F10 only. */
static BOOL system_has_menu_key(void) {
#ifdef _WIN32
    return GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "wine_get_version") == NULL;
#else
    return YES;
#endif
}

/* The menu of the text, although a view around it has one, and only that */
static void test_menu_key_of_a_text_opens_one_menu(void) {
    for (int kind = 0; kind < 3; kind++) {
        for (int which = 0; which < 2; which++) {
            Program p = make_program(YES);
            NSView *text;
            if (kind == 0) {
                NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 20, 200, 24)];
                field.stringValue = @"some words";
                text = field;
            } else {
                NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(20, 20, 200, 100)];
                view.string = @"more words";
                view.editable = kind == 1;
                text = view;
            }
            [p.window.contentView addSubview:text];
            show_program(p, text);
            __block int menus = 0, rows = 0;
            user(^{
                menus = (int)[_CRPopupSession currentSession].popups.count;
                rows = (int)open_menu().menuLayout.rows.count;
                user_key(p.window, UserKeyEscape, 0);
            });
            user_key(p.window, g_keys[which].key, g_keys[which].flags);
            no_more_acts();
            if (which == 1 && menus == 0 && !system_has_menu_key()) {
                ASSERT_TRUE(logged(@[])); /* (nor the menu of the view around it) */
                end_program(p);
                continue;
            }
            if (menus != 1) fprintf(stderr, "  text %d, key %d\n", kind, which);
            ASSERT_EQ(menus, 1);
            ASSERT_TRUE(rows > 2); /* (Cut, Copy, Paste, ...) */
            ASSERT_TRUE([_CRPopupSession currentSession] == nil);
            ASSERT_TRUE(logged(@[]));
            end_program(p);
        }
    }
}

/* --- The menus of the system or the toolkit --- */

static void test_menu_key_with_the_menus_of_the_system(void) {
    for (int which = 0; which < 2; which++) {
        Program p = make_program(NO);
        NSRect anchor = NSMakeRect(30, 60, 100, 20);
        CRMenuKeyView *view = add_view(p, anchor);
        show_program(p, view);
        __block BOOL native = NO, placed = NO, first = YES;
        __block NSPoint at = NSZeroPoint;
        user(^{
            native = native_menu() != 0;
            placed = native_menu_origin(&at);
#ifndef _WIN32
            GtkWidget *menu = native_menu(), *selected = menu ? gtk_menu_shell_get_selected_item(GTK_MENU_SHELL(menu)) : NULL;
            GList *items = menu ? gtk_container_get_children(GTK_CONTAINER(menu)) : NULL;
            first = selected && items && items->data == selected;
            g_list_free(items);
#endif
        });
        user_key(p.window, g_keys[which].key, g_keys[which].flags);
        no_more_acts();
        ASSERT_TRUE(native);
        ASSERT_TRUE(first); /* (Windows chooses the first one with the first arrow key) */
        NSRect place = on_screen(view, anchor);
        if (placed) {
            ASSERT_DOUBLE_EQ(at.x, NSMinX(place), 6);
            ASSERT_DOUBLE_EQ(at.y, NSMaxY(place), 6);
        }
        ASSERT_TRUE(logged(@[ @"open View", @"close View" ]));
        ASSERT_TRUE(p.window.firstResponder == view);
        ASSERT_TRUE(!native_menu());
        end_program(p);
    }
}

/* In a view which is scrolled, also with the selection out of sight */
static void test_menu_key_with_the_menus_of_the_system_in_a_scroll_view(void) {
    static const CGFloat selections[] = { 420, 100 }; /* with 400 to 500 in sight */
    for (int i = 0; i < 2; i++) {
        Program p = make_program(NO);
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 150, 200, 100)];
        CRMenuKeyView *view = [[CRMenuKeyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 1000)];
        view.menu = make_menu(@"View", p.target);
        for (int more = 0; more < 10; more++) add(view.menu, @"More", p.target);
        view.selectionAnchorRect = NSMakeRect(0, selections[i], 200, 20);
        scroll.documentView = view;
        [p.window.contentView addSubview:scroll];
        show_program(p, view);
        [view scrollPoint:NSMakePoint(0, 400)];
#ifndef _WIN32
        /* room for the menu below */
        [p.window setFrameTopLeftPoint:NSMakePoint(100, NSMaxY(NSScreen.mainScreen.frame) - 60)];
#endif
        menu_pump();
        __block BOOL placed = NO;
        __block NSPoint at = NSZeroPoint;
        user(^{
            menu_pump(); /* it stays there */
            placed = native_menu_origin(&at);
        });
        user_key(p.window, UserKeyF10, SHIFT);
        no_more_acts();
        ASSERT_TRUE(placed);
        ASSERT_DOUBLE_EQ(at.y, NSMinY(on_screen(scroll, scroll.bounds)) + (i == 0 ? 40 : 0), 6);
        ASSERT_TRUE(logged(@[ @"open View", @"close View" ]));
        end_program(p);
    }
}

#ifdef _WIN32
/* The system asks for a menu too, without a position after these keys, and with one after a click: that opens none of its
   own, and a click opens one menu */
static void test_menu_key_the_message_of_the_system_opens_no_second_menu(void) {
    Program p = make_program(YES);
    CRMenuKeyView *view = add_view(p, NSMakeRect(30, 60, 100, 20));
    show_program(p, view);
    HWND hwnd = _cr_win32_window_hwnd(p.window);
    SendMessageW(hwnd, WM_CONTEXTMENU, (WPARAM)hwnd, (LPARAM)-1);
    menu_pump();
    ASSERT_TRUE(logged(@[]));
    user(^{
        user_act(view, NSMakePoint(50, 50), UP, 3);
        user_key(p.window, UserKeyEscape, 0);
    });
    user_act(view, NSMakePoint(50, 50), DOWN, 3);
    no_more_acts();
    ASSERT_TRUE(logged(@[ @"open View", @"close View" ]));
    /* the key which is held down, and has closed its menu, does not open it again and again */
    user_hold(SHIFT);
    SendMessageW(hwnd, WM_SYSKEYDOWN, VK_F10, (LPARAM)(1 | (KF_REPEAT << 16)));
    user_hold(0);
    menu_pump();
    ASSERT_TRUE(logged(@[]));
    end_program(p);
}
#endif

#else /* GTK 4: its own menus */

static GtkWidget *g_shown;

static GtkWidget *open_popover(NSWindow *window) {
    GtkWidget *found = _cr_gtk_test_find_type([window _gtkWindowWidget], GTK_TYPE_POPOVER_MENU);
    return found && gtk_widget_get_mapped(found) ? found : NULL;
}

static void check_gtk4(Program p, NSView *view, NSRect anchor, NSArray<NSString *> *wanted) {
    static const struct { guint key, state; } keys[] = { { GDK_KEY_F10, GDK_SHIFT_MASK }, { GDK_KEY_Menu, 0 } };
    for (int which = 0; which < 2; which++) {
        __block GdkRectangle at = { 0, 0, 0, 0 };
        g_shown = NULL;
        _crb_app_perform_when_idle(^{
            g_shown = open_popover(p.window);
            if (!g_shown) return;
            _cr_gtk_test_popover_pointing_to(g_shown, &at);
            gtk_popover_popdown(GTK_POPOVER(g_shown));
        });
        _cr_gtk_test_window_key([p.window _gtkWindowWidget], keys[which].key, 0, keys[which].state);
        menu_pump();
        ASSERT_TRUE(g_shown != NULL);
        ASSERT_DOUBLE_EQ(at.x, anchor.origin.x, 1);
        ASSERT_DOUBLE_EQ(at.y, anchor.origin.y, 1);
        ASSERT_DOUBLE_EQ(at.height, anchor.size.height, 1);
        ASSERT_TRUE(logged(wanted));
        ASSERT_TRUE(p.window.firstResponder == view);
    }
}

static void test_menu_key_with_the_popovers_of_gtk(void) {
    Program p = make_program(YES);
    CRMenuKeyView *view = add_view(p, NSMakeRect(30, 60, 100, 20));
    show_program(p, view);
    check_gtk4(p, view, view.selectionAnchorRect, @[ @"open View", @"close View" ]);
    end_program(p);

    p = make_program(YES);
    NSTableView *table = add_table(p, [NSTableView class]);
    show_program(p, table);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:3] byExtendingSelection:NO];
    menu_pump();
    check_gtk4(p, table, [table rectOfRow:3], @[ @"clicked 3", @"open Table", @"close Table" ]);
    end_program(p);
}

#endif /* HAS_POPUPS */

void run_menu_key_tests(void) {
#ifdef HAS_POPUPS
    RUN_TEST(test_menu_key_opens_the_menu_below_the_selection);
    RUN_TEST(test_menu_key_the_arrows_and_return_choose);
    RUN_TEST(test_menu_key_of_views_without_a_selection_or_a_menu);
    RUN_TEST(test_menu_key_of_a_popup_button);
    RUN_TEST(test_menu_key_with_the_selection_scrolled_out);
    RUN_TEST(test_menu_key_of_a_table);
    RUN_TEST(test_menu_key_of_an_outline);
    RUN_TEST(test_menu_key_a_shortcut_of_the_program_wins);
    RUN_TEST(test_menu_key_an_event_monitor_and_key_down_win);
    RUN_TEST(test_menu_key_other_modifiers);
    RUN_TEST(test_menu_key_of_a_text_opens_one_menu);
    RUN_TEST(test_menu_key_with_the_menus_of_the_system);
    RUN_TEST(test_menu_key_with_the_menus_of_the_system_in_a_scroll_view);
#ifdef _WIN32
    RUN_TEST(test_menu_key_the_message_of_the_system_opens_no_second_menu);
#endif
#else
    RUN_TEST(test_menu_key_with_the_popovers_of_gtk);
#endif
}
