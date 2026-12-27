/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The menus without a menu bar which ApeKitten draws: context menus of views, the lists of pop-up buttons and combo boxes, the
 * menus of text fields and text views. How they open and where, what is chosen at first, what is performed and when, how
 * they are closed, and that the toolkit's own menus are there as before when the modern ones are switched off or can't be shown.
 * The events are those of GTK, the clock is the test's. A menu runs its loop until it is closed, so the user of a test acts
 * from the main loop. Suite "moderncontext" (--suite=moderncontext). GTK 4: only that its own menus stay.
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

static void pump(void) {
    for (int i = 0; i < 20; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

#if CR_GTK == 3

/* --- The program --- */

static NSMutableArray<NSString *> *g_told;

@interface CRContextTestTarget : NSObject <NSMenuDelegate, NSComboBoxDelegate>
@property (nonatomic, copy) void (^onAction)(void); /* also when the list of a combo box is to open */
@end
@implementation CRContextTestTarget
- (void)act:(NSMenuItem *)sender {
    [g_told addObject:[@"do " stringByAppendingString:sender.title]];
    if ([_CRPopupSession currentSession]) [g_told addObject:@"(a session is open)"];
    if (self.onAction) self.onAction();
}
- (void)choose:(NSPopUpButton *)sender {
    [g_told addObject:[@"chose " stringByAppendingString:sender.titleOfSelectedItem ?: @"nothing"]];
    if ([_CRPopupSession currentSession]) [g_told addObject:@"(a session is open)"];
}
- (void)pick:(NSComboBox *)sender {
    [g_told addObject:[NSString stringWithFormat:@"picked %@, %d", sender.stringValue, (int)sender.indexOfSelectedItem]];
    if ([_CRPopupSession currentSession]) [g_told addObject:@"(a session is open)"];
}
- (void)comboBoxWillPopUp:(NSNotification *)n {
    [g_told addObject:@"will open"];
    if (self.onAction) self.onAction();
    (void)n;
}
- (void)comboBoxWillDismiss:(NSNotification *)n { (void)n; [g_told addObject:@"will close"]; }
- (void)comboBoxSelectionDidChange:(NSNotification *)n {
    [g_told addObject:[NSString stringWithFormat:@"selection %d", (int)((NSComboBox *)n.object).indexOfSelectedItem]];
}
- (void)controlTextDidChange:(NSNotification *)n { (void)n; [g_told addObject:@"typed"]; }
- (void)menuNeedsUpdate:(NSMenu *)menu {[g_told addObject:[@"update " stringByAppendingString:menu.title]]; }
- (void)menuWillOpen:(NSMenu *)menu { [g_told addObject:[@"open " stringByAppendingString:menu.title]]; }
- (void)menuDidClose:(NSMenu *)menu { [g_told addObject:[@"close " stringByAppendingString:menu.title]]; }
@end

/* Its menu is opened by a key too */
@interface CRContextTestView : NSView
@property (nonatomic, strong) NSMutableString *buttons; /* what it got of the right one */
@end
@implementation CRContextTestView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event { [NSMenu popUpContextMenu:self.menu withEvent:event forView:self]; }
- (void)rightMouseDown:(NSEvent *)event {
    [_buttons appendString:@"down "];
    [super rightMouseDown:event];
}
- (void)rightMouseUp:(NSEvent *)event {
    [_buttons appendString:@"up "];
    [super rightMouseUp:event];
}
@end

typedef struct {
    NSWindow *window;
    CRContextTestView *area; /* with a menu: One, Two, -, More > (Deep), Three */
    NSPopUpButton *popup;    /* Red, Green (selected), Blue (disabled), Black */
    NSTextField *field;
    NSTextView *text;
    CRContextTestTarget *target;
} Program;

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
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *more = [menu addItemWithTitle:@"More" action:NULL keyEquivalent:@""];
    more.submenu = [[NSMenu alloc] initWithTitle:@"More"];
    more.submenu.delegate = target;
    add(more.submenu, @"Deep", target);
    add(menu, @"Three", target);
    return menu;
}

static void begin(BOOL modern) {
    render_prepare_colours();
    g_told = [NSMutableArray array];
    _CRModernMenuResetForTests(modern ? -1 : 0);
    CRSetModernMenusEnabled(YES);
    _CRModernMenuClock = test_clock;
}

static Program make_program(BOOL modern) {
    begin(modern);
    Program p;
    p.target = [[CRContextTestTarget alloc] init];
    p.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 300)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                     NSWindowStyleMaskResizable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    p.window.releasedWhenClosed = NO;
    NSView *content = p.window.contentView;
    p.area = [[CRContextTestView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
    p.area.menu = make_menu(@"Area", p.target);
    [content addSubview:p.area];
    p.popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, 250, 240, 26) pullsDown:NO];
    [p.popup addItemsWithTitles:@[ @"Red", @"Green", @"Blue", @"Black" ]];
    [p.popup itemAtIndex:2].enabled = NO;
    [p.popup selectItemAtIndex:1];
    p.popup.target = p.target;
    p.popup.action = @selector(choose:);
    [content addSubview:p.popup];
    p.field = [[NSTextField alloc] initWithFrame:NSMakeRect(280, 250, 110, 24)];
    p.field.stringValue = @"some words";
    [content addSubview:p.field];
    p.text = [[NSTextView alloc] initWithFrame:NSMakeRect(20, 120, 300, 100)];
    p.text.string = @"more words";
    [content addSubview:p.text];
    render_make_key(p.window);
    pump();
    [g_told removeAllObjects];
    return p;
}

static void end_program(Program p) {
    p.target.onAction = nil;
    [p.window close];
    pump();
    _CRModernMenuClock = NULL;
    _CRModernMenuResetForTests(-1);
}

static BOOL logged(NSArray<NSString *> *wanted) {
    BOOL same = [g_told isEqual:wanted];
    if (!same) fprintf(stderr, "  got: %s\n", [g_told componentsJoinedByString:@", "].UTF8String);
    [g_told removeAllObjects];
    return same;
}

/* --- What is open --- */

static int open_menus(void) { return (int)[_CRPopupSession currentSession].popups.count; }

static _CRModernMenuView *menu_view(int level) {
    NSArray<_CRPopupWindow *> *popups = [_CRPopupSession currentSession].popups;
    return level < (int)popups.count ? (_CRModernMenuView *)popups[(NSUInteger)level].contentView : nil;
}

/* The titles of the rows: "-" a separator, "!" before a disabled one, "*" before one with a check mark */
static NSString *rows_of(int level) {
    NSMutableArray *titles = [NSMutableArray array];
    for (_CRModernMenuRow *row in menu_view(level).menuLayout.rows) {
        NSString *title = row.title.length > 0 ? row.title : @"-";
        if (row.title.length > 0 && !row.enabled) title = [@"!" stringByAppendingString:title];
        if (row.state == NSControlStateValueOn) title = [@"*" stringByAppendingString:title];
        [titles addObject:title];
    }
    return [titles componentsJoinedByString:@","];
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

/* --- The user --- */

typedef enum { MOVE, DOWN, UP } Act;

static void act_on(GtkWidget *w, NSPoint at, Act act, guint button) {
    guint held = button == 3 ? GDK_BUTTON3_MASK : button ? GDK_BUTTON1_MASK : 0;
    if (act == MOVE) _cr_gtk_test_motion(w, at.x, at.y, held);
    else if (act == DOWN) _cr_gtk_test_press(w, at.x, at.y, button, 1, 0);
    else _cr_gtk_test_release(w, at.x, at.y, button, 0);
}

static void act_at(NSView *view, NSPoint at, Act act, guint button) { act_on([view _gtkWidget], at, act, button); }

static void click(NSView *view, NSPoint at, guint button) {
    act_at(view, at, DOWN, button);
    act_at(view, at, UP, button);
}

static void on_row(int level, int row, Act act, guint button) {
    _CRModernMenuView *view = menu_view(level);
    if (!view) return;
    NSRect r = [view rectOfRow:row];
    act_at(view, NSMakePoint(floor(NSMidX(r)), floor(NSMidY(r))), act, button);
}

/* The first move in a menu which has just opened may be none */
static void go_to_row(int level, int row, guint button) {
    on_row(level, row ? 0 : 1, MOVE, button);
    on_row(level, row, MOVE, button);
}

static void click_row(int level, int row) {
    go_to_row(level, row, 0);
    on_row(level, row, DOWN, 1);
    on_row(level, row, UP, 1);
}

static void key(NSWindow *window, guint keyval) { _cr_gtk_test_window_key([window _gtkWindowWidget], keyval, 0, 0); }

static gboolean later_cb(gpointer data) {
    void (^block)(void) = (__bridge_transfer void (^)(void))data;
    block();
    return G_SOURCE_REMOVE;
}

/* From the main loop, also from the loop of a menu which was opened from here (the main queue does not run its next block
   before the one it runs is over) */
static void later(void (^block)(void)) {
    g_idle_add_full(G_PRIORITY_DEFAULT, later_cb, (__bridge_retained void *)[block copy], NULL);
}

/* What the user does once the loop of the menu runs. A menu which is still open after that is closed: the test fails then, but
   does not hang. */
static void user(void (^acts)(void)) {
    later(^{
        acts();
        [[_CRPopupSession currentSession] end];
        GtkWidget *menu = native_menu();
        if (menu) gtk_menu_shell_deactivate(GTK_MENU_SHELL(menu));
    });
}

/* --- Context menus --- */

static void test_context_opens_at_the_pointer(void) {
    Program p = make_program(YES);
    __block int count = 0, x = 0, y = 0, stays = 0, highlighted = 0, focused = 0;
    __block NSString *rows = nil;
    __block BOOL native = YES;
    NSPoint at = NSMakePoint(60, 30);
    user(^{
        _CRModernMenuView *view = menu_view(0);
        count = open_menus();
        rows = rows_of(0);
        native = native_menu() != NULL;
        highlighted = (int)view.highlightedRow;
        focused = (int)view.focusedRow;
        gdk_window_get_origin(gtk_widget_get_window([view.window _gtkWindowWidget]), &x, &y);
        x += (int)view.menuRect.origin.x;
        y += (int)view.menuRect.origin.y;
        /* the release of the click which opened it leaves it open */
        act_at(p.area, at, UP, 3);
        stays = open_menus();
        click_row(0, 1);
    });
    act_at(p.area, at, DOWN, 3);
    ASSERT_EQ(count, 1);
    ASSERT_STR_EQ(rows.UTF8String, "One,Two,-,More,Three");
    ASSERT_TRUE(!native);
    ASSERT_EQ(highlighted, -1);
    ASSERT_EQ(focused, -1);
    ASSERT_EQ(stays, 1);
    ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area", @"do Two" ]));
    int wx, wy, ax, ay;
    GtkWidget *top = [p.window _gtkWindowWidget];
    gdk_window_get_origin(gtk_widget_get_window(top), &wx, &wy);
    gtk_widget_translate_coordinates([p.area _gtkWidget], top, (int)at.x, (int)at.y, &ax, &ay);
    /* beside the pointer, and its first row begins at the pointer's height */
    ASSERT_EQ(x, wx + ax + 1);
    ASSERT_EQ(y, wy + ay - 3);
    pump();
    ASSERT_TRUE(logged(@[]));
    ASSERT_TRUE(native_menu() == NULL);
    end_program(p);
}

static void test_context_press_drag_release(void) {
    Program p = make_program(YES);
    user(^{
        go_to_row(0, 4, 3);
        on_row(0, 4, UP, 3);
    });
    act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
    ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area", @"do Three" ]));
    end_program(p);
}

/* The menu was opened by a click; then a press on one row is released on another */
static void test_context_release_on_another_row(void) {
    for (guint button = 1; button <= 3; button += 2) {
        Program p = make_program(YES);
        user(^{
            act_at(p.area, NSMakePoint(60, 30), UP, 3);
            go_to_row(0, 1, 0);
            on_row(0, 1, DOWN, button);
            on_row(0, 4, MOVE, button);
            on_row(0, 4, UP, button);
        });
        act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
        ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area", @"do Three" ]));
        end_program(p);
    }
}

/* ...or outside: that closes the menu. Then the next one opens as ever. */
static void test_context_release_outside(void) {
    Program p = make_program(YES);
    for (guint button = 1; button <= 3; button += 2) {
        __block int pressed = 0, left = -1;
        user(^{
            act_at(p.area, NSMakePoint(60, 30), UP, 3);
            go_to_row(0, 1, 0);
            on_row(0, 1, DOWN, button);
            act_at(p.area, NSMakePoint(12, 10), MOVE, button);
            act_at(p.area, NSMakePoint(10, 10), MOVE, button);
            pressed = open_menus();
            act_at(p.area, NSMakePoint(10, 10), UP, button);
            left = open_menus();
        });
        act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
        ASSERT_EQ(pressed, 1);
        ASSERT_EQ(left, 0);
        ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area" ]));
        pump();
        ASSERT_TRUE(logged(@[]));
        ASSERT_EQ(open_menus(), 0);
    }
    end_program(p);
}

/* An item of the menu bar, which has nothing to do with the view of the context menu */
static void test_context_key_equivalent_of_the_main_menu(void) {
    Program p = make_program(YES);
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *file = [main addItemWithTitle:@"File" action:NULL keyEquivalent:@""];
    file.submenu = [[NSMenu alloc] initWithTitle:@"File"];
    NSMenuItem *save = add(file.submenu, @"Save", p.target);
    save.keyEquivalent = @"s";
    save.keyEquivalentModifierMask = NSEventModifierFlagControl;
    NSApp.mainMenu = main;
    pump();
    [g_told removeAllObjects];
    __block int left = -1;
    user(^{
        act_at(p.area, NSMakePoint(60, 30), UP, 3);
        _cr_gtk_test_window_key([p.window _gtkWindowWidget], GDK_KEY_s, 0, GDK_CONTROL_MASK);
        left = open_menus();
    });
    act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
    ASSERT_EQ(left, 0);
    ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area", @"do Save" ]));
    NSApp.mainMenu = nil;
    end_program(p);
}

/* Alt goes to the session while the pointer rests on the row. A press and a release of the button follow. */
static void test_context_alternate_item(void) {
    Program p = make_program(YES);
    NSMenuItem *other = [[NSMenuItem alloc] initWithTitle:@"Two again" action:@selector(act:) keyEquivalent:@""];
    other.target = p.target;
    other.keyEquivalentModifierMask = NSEventModifierFlagOption;
    other.alternate = YES;
    [p.area.menu insertItem:other atIndex:2];
    __block NSString *before = nil, *during = nil, *after = nil;
    __block int left = -1;
    user(^{
        act_at(p.area, NSMakePoint(60, 30), UP, 3);
        GtkWidget *window = [p.window _gtkWindowWidget];
        go_to_row(0, 1, 0);
        before = rows_of(0);
        _cr_gtk_test_send_key(window, GDK_KEY_PRESS, GDK_KEY_Alt_L, 0);
        during = rows_of(0);
        _cr_gtk_test_send_key(window, GDK_KEY_RELEASE, GDK_KEY_Alt_L, GDK_MOD1_MASK);
        after = rows_of(0);
        left = open_menus();
        /* by the keyboard, Alt goes up before Return */
        key(p.window, GDK_KEY_Home);
        key(p.window, GDK_KEY_Down);
        _cr_gtk_test_send_key(window, GDK_KEY_PRESS, GDK_KEY_Alt_L, 0);
        _cr_gtk_test_send_key(window, GDK_KEY_PRESS, GDK_KEY_Return, GDK_MOD1_MASK);
        _cr_gtk_test_send_key(window, GDK_KEY_RELEASE, GDK_KEY_Alt_L, GDK_MOD1_MASK);
        _cr_gtk_test_send_key(window, GDK_KEY_RELEASE, GDK_KEY_Return, 0);
    });
    act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
    ASSERT_STR_EQ(before.UTF8String, "One,Two,-,More,Three");
    ASSERT_STR_EQ(during.UTF8String, "One,Two again,-,More,Three");
    ASSERT_STR_EQ(after.UTF8String, "One,Two,-,More,Three");
    ASSERT_EQ(left, 1);
    ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area", @"do Two again" ]));
    end_program(p);
}

static void test_context_submenu(void) {
    Program p = make_program(YES);
    __block int count = 0;
    user(^{
        act_at(p.area, NSMakePoint(60, 30), UP, 3);
        click_row(0, 3);
        count = open_menus();
        click_row(1, 0);
    });
    act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
    ASSERT_EQ(count, 2);
    ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"update More", @"open More", @"close More", @"close Area", @"do Deep" ]));
    end_program(p);
}

/* A row of an open menu on the screen */
static NSRect row_on_screen(int level, int row) {
    _CRModernMenuView *view = menu_view(level);
    if (!view) return NSZeroRect;
    int x, y;
    gdk_window_get_origin(gtk_widget_get_window([view.window _gtkWindowWidget]), &x, &y);
    return NSOffsetRect([view rectOfRow:row], x, y);
}

/* The first row of a submenu is in line with the row which opens it, on either side of the menu */
static void test_context_submenu_is_in_line(void) {
    Program p = make_program(YES);
    for (int side = 0; side < 2; side++) {
        if (side) {
            GdkMonitor *monitor = gdk_display_get_monitor(gdk_display_get_default(), 0);
            GdkRectangle screen;
            gdk_monitor_get_workarea(monitor, &screen);
            gtk_window_move(GTK_WINDOW([p.window _gtkWindowWidget]), screen.x + screen.width - 400, screen.y + 50);
            pump();
        }
        __block NSRect row = NSZeroRect, first = NSZeroRect;
        user(^{
            act_at(p.area, NSMakePoint(60, 30), UP, 3);
            click_row(0, 3);
            row = row_on_screen(0, 3);
            first = row_on_screen(1, 0);
        });
        act_at(p.area, NSMakePoint(side ? 390 : 60, 30), DOWN, 3);
        ASSERT_TRUE(row.size.height > 0 && first.size.height > 0);
        ASSERT_DOUBLE_EQ(NSMinY(first), NSMinY(row), 0);
        ASSERT_TRUE(side ? NSMaxX(first) < NSMidX(row) : NSMinX(first) > NSMidX(row));
        pump();
    }
    end_program(p);
}

static void test_context_is_dismissed(void) {
    Program p = make_program(YES);
    for (int how = 0; how < 2; how++) {
        __block int left = -1;
        user(^{
            act_at(p.area, NSMakePoint(60, 30), UP, 3);
            if (how == 0) key(p.window, GDK_KEY_Escape);
            else click(p.window.contentView, NSMakePoint(395, 110), 1);
            left = open_menus();
        });
        act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
        ASSERT_EQ(left, 0);
        ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area" ]));
        pump();
    }
    end_program(p);
}

/* A secondary press outside closes the menu and opens the one of the view it is on */
static void test_context_opens_again_elsewhere(void) {
    Program p = make_program(YES);
    __block int left = -1, again = 0;
    user(^{
        act_at(p.area, NSMakePoint(300, 60), UP, 3);
        act_at(p.area, NSMakePoint(10, 10), DOWN, 3);
        left = open_menus();
    });
    act_at(p.area, NSMakePoint(300, 60), DOWN, 3);
    /* the release and the press come from the main loop now, with its next frames */
    dispatch_source_t wait = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(wait, DISPATCH_TIME_NOW, 5 * NSEC_PER_MSEC, 0);
    dispatch_source_set_event_handler(wait, ^{
        if (open_menus() == 0) return;
        again = open_menus();
        act_at(p.area, NSMakePoint(10, 10), UP, 3);
        click_row(0, 0);
    });
    dispatch_resume(wait);
    for (int i = 0; i < 20 && !again; i++) pump();
    dispatch_source_cancel(wait);
    pump();
    ASSERT_EQ(left, 0);
    ASSERT_EQ(again, 1);
    ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area", @"update Area", @"open Area", @"close Area", @"do One" ]));
    end_program(p);
}

/* ... also when that is a view of another window. The primary button only closes the menu there. */
static void test_context_opens_again_in_another_window(void) {
    for (guint button = 1; button <= 3; button += 2) {
        Program p = make_program(YES);
        NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(600, 100, 200, 100)
                                                      styleMask:NSWindowStyleMaskTitled
                                                        backing:NSBackingStoreBuffered
                                                          defer:NO];
        other.releasedWhenClosed = NO;
        CRContextTestView *view = [[CRContextTestView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
        view.menu = make_menu(@"Other", p.target);
        view.buttons = [NSMutableString string];
        [other.contentView addSubview:view];
        [other orderFront:nil];
        render_make_key(p.window);
        pump();
        [g_told removeAllObjects];
        __block int left = -1, again = 0;
        user(^{
            act_at(p.area, NSMakePoint(300, 60), UP, 3);
            act_at(view, NSMakePoint(10, 10), DOWN, button);
            left = open_menus();
        });
        act_at(p.area, NSMakePoint(300, 60), DOWN, 3);
        dispatch_source_t wait = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(wait, DISPATCH_TIME_NOW, 5 * NSEC_PER_MSEC, 0);
        dispatch_source_set_event_handler(wait, ^{
            if (open_menus() == 0) return;
            again = open_menus();
            act_at(view, NSMakePoint(10, 10), UP, button);
            click_row(0, 0);
        });
        dispatch_resume(wait);
        for (int i = 0; i < (button == 3 ? 20 : 3) && !again; i++) pump();
        dispatch_source_cancel(wait);
        pump();
        [other close];
        BOOL opens = button == 3;
        ASSERT_EQ(left, 0);
        ASSERT_EQ(again, opens);
        ASSERT_TRUE(logged(opens ? @[ @"update Area", @"open Area", @"close Area", @"update Other", @"open Other",
                                      @"close Other", @"do One" ]
                                 : @[ @"update Area", @"open Area", @"close Area" ]));
        end_program(p);
    }
}

/* As the display does it: it waits for its turn */
static void queue_button(NSView *view, GdkEventType type, NSPoint at, guint button) {
    GtkWidget *w = [view _gtkWidget];
    GdkEvent *event = gdk_event_new(type);
    double x = 0, y = 0;
    event->button.window = g_object_ref(_cr_gtk_test_event_window(w, at.x, at.y, &x, &y));
    event->button.send_event = TRUE; /* (else its time counts for the grab) */
    event->button.time = _cr_gtk_test_next_time();
    event->button.x = x;
    event->button.y = y;
    event->button.button = button;
    gdk_event_set_device(event, _cr_gtk_test_pointer_device(w));
    gdk_event_put(event);
    gdk_event_free(event);
}

static gboolean second_menu_cb(gpointer data) { return ((__bridge BOOL (^)(void))data)() ? G_SOURCE_CONTINUE : G_SOURCE_REMOVE; }

/* The release of that press is there already when the menu is closed: it still comes after the press. Else the next menu, and
   the view, wait for it as long as they are there. */
static void test_context_again_by_a_quick_click(void) {
    Program p = make_program(YES);
    p.area.buttons = [NSMutableString string];
    __block int again = 0, open = 0, ticks = 0;
    __block _CRPopupSession *first = nil;
    later(^{
        first = [_CRPopupSession currentSession];
        act_at(p.area, NSMakePoint(300, 60), UP, 3);
        queue_button(p.area, GDK_BUTTON_PRESS, NSMakePoint(10, 10), 3);
        queue_button(p.area, GDK_BUTTON_RELEASE, NSMakePoint(10, 10), 3);
    });
    /* A row of the second menu, once the release has had its time too; then the menu is closed in any case */
    __attribute__((objc_precise_lifetime)) BOOL (^step)(void) = ^BOOL {
        _CRPopupSession *session = [_CRPopupSession currentSession];
        BOOL second = session && session != first;
        if (++ticks < 150 && (!second || ++open < 5)) return YES;
        if (second) {
            again = open_menus();
            click_row(0, 0);
        }
        [[_CRPopupSession currentSession] end];
        ticks = 150;
        return NO;
    };
    g_timeout_add(20, second_menu_cb, (__bridge void *)step);
    act_at(p.area, NSMakePoint(300, 60), DOWN, 3);
    while (ticks < 150) g_main_context_iteration(NULL, TRUE);
    pump();
    first = nil;
    ASSERT_EQ(again, 1);
    ASSERT_STR_EQ(p.area.buttons.UTF8String, "down up down up ");
    ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area", @"update Area", @"open Area", @"close Area", @"do One" ]));
    end_program(p);
}

static void test_context_by_a_key(void) {
    Program p = make_program(YES);
    [p.window makeFirstResponder:p.area];
    __block int focused = -2;
    user(^{
        focused = (int)menu_view(0).focusedRow;
        key(p.window, GDK_KEY_Down);
        key(p.window, GDK_KEY_Return);
    });
    key(p.window, GDK_KEY_m);
    ASSERT_EQ(focused, 0);
    ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area", @"do Two" ]));
    end_program(p);
}

/* In a corner of the screen the whole menu is on it */
static void test_context_near_the_edges(void) {
    Program p = make_program(YES);
    GdkMonitor *monitor = gdk_display_get_primary_monitor(gdk_display_get_default());
    if (!monitor) monitor = gdk_display_get_monitor(gdk_display_get_default(), 0);
    GdkRectangle screen;
    gdk_monitor_get_workarea(monitor, &screen);
    gtk_window_move(GTK_WINDOW([p.window _gtkWindowWidget]), screen.x + screen.width - 400, screen.y + screen.height - 300);
    pump();
    __block NSRect menu = NSZeroRect;
    user(^{
        _CRModernMenuView *view = menu_view(0);
        int x, y;
        gdk_window_get_origin(gtk_widget_get_window([view.window _gtkWindowWidget]), &x, &y);
        menu = NSOffsetRect(view.menuRect, x, y);
    });
    act_at(p.area, NSMakePoint(395, 95), DOWN, 3);
    ASSERT_TRUE(menu.size.width > 0.0);
    /* left of the pointer; moved up, not above it */
    ASSERT_DOUBLE_EQ(NSMaxX(menu), screen.x + screen.width - 5, 0);
    ASSERT_DOUBLE_EQ(NSMaxY(menu), screen.y + screen.height - 3, 0);
    ASSERT_TRUE(NSMinX(menu) >= screen.x && NSMinY(menu) >= screen.y);
    end_program(p);
}

/* Counts the presses which a widget gets */
static gboolean count_presses_cb(GtkWidget *w, GdkEvent *event, gpointer count) {
    (void)w;
    if (event->type == GDK_BUTTON_PRESS) (*(int *)count)++;
    return FALSE;
}

/* The view has taken the press: the widget under it does not get it after the menu of the view, and shows none of its own */
static void test_context_menu_of_a_field_is_the_only_one(void) {
    Program p = make_program(YES);
    p.field.menu = make_menu(@"Field", p.target);
    int presses = 0;
    g_signal_connect([p.field _gtkWidget], "event", G_CALLBACK(count_presses_cb), &presses);
    __block NSString *rows = nil;
    user(^{
        rows = rows_of(0);
        act_at(p.field, NSMakePoint(20, 10), UP, 3);
        key(p.window, GDK_KEY_Escape);
    });
    act_at(p.field, NSMakePoint(20, 10), DOWN, 3);
    ASSERT_STR_EQ(rows.UTF8String, "One,Two,-,More,Three");
    ASSERT_TRUE(logged(@[ @"update Field", @"open Field", @"close Field" ]));
    pump();
    ASSERT_TRUE(native_menu() == NULL);
    ASSERT_EQ(open_menus(), 0);
    ASSERT_EQ(presses, 0);
    end_program(p);
}

/* The program opens a menu while the loop of another one runs: the first is closed, the second works */
static void test_context_opened_while_another_is_open(void) {
    Program p = make_program(YES);
    NSMenu *second = make_menu(@"Second", p.target);
    __block int inner = 0;
    user(^{
        user(^{
            inner = open_menus();
            click_row(0, 0);
        });
        [NSMenu popUpContextMenu:second withEvent:(NSEvent * _Nonnull)nil forView:p.popup];
    });
    act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
    ASSERT_EQ(inner, 1);
    ASSERT_TRUE([g_told containsObject:@"close Area"] && [g_told containsObject:@"close Second"]);
    ASSERT_TRUE([g_told containsObject:@"do One"]);
    ASSERT_EQ(open_menus(), 0);
    end_program(p);
}

static void test_context_whose_view_or_window_goes_away(void) {
    for (int how = 0; how < 2; how++) {
        Program p = make_program(YES);
        __block int left = -1;
        user(^{
            if (how == 0) {
                [p.area removeFromSuperview];
                key(p.window, GDK_KEY_Escape);
            } else {
                [p.window close];
            }
            left = open_menus();
        });
        act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
        ASSERT_EQ(left, 0);
        ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area" ]));
        end_program(p);
    }
}

/* The action runs a modal session; menus work in there */
static void test_context_in_a_modal_session(void) {
    Program p = make_program(YES);
    __block int inside = 0;
    p.target.onAction = ^{
        p.target.onAction = nil;
        NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(150, 150, 200, 120)
                                                    styleMask:NSWindowStyleMaskTitled
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
        panel.releasedWhenClosed = NO;
        CRContextTestView *view = [[CRContextTestView alloc] initWithFrame:NSMakeRect(0, 0, 200, 120)];
        view.menu = make_menu(@"Panel", p.target);
        [panel.contentView addSubview:view];
        later(^{
            pump();
            user(^{
                inside = open_menus();
                act_at(view, NSMakePoint(10, 10), UP, 3);
                click_row(0, 1);
            });
            act_at(view, NSMakePoint(10, 10), DOWN, 3);
            [NSApp stopModal];
        });
        [NSApp runModalForWindow:panel];
        [panel close];
    };
    user(^{
        act_at(p.area, NSMakePoint(60, 30), UP, 3);
        click_row(0, 0);
    });
    act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
    ASSERT_EQ(inside, 1);
    ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"close Area", @"do One", @"update Panel", @"open Panel",
                          @"close Panel", @"do Two" ]));
    end_program(p);
}

static void test_context_in_a_sheet_and_over_a_blocked_window(void) {
    Program p = make_program(YES);
    NSWindow *sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    sheet.releasedWhenClosed = NO;
    CRContextTestView *view = [[CRContextTestView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    view.menu = make_menu(@"Sheet", p.target);
    [sheet.contentView addSubview:view];
    [p.window beginSheet:sheet completionHandler:nil];
    pump();
    __block int inside = 0, blocked = -1;
    __block BOOL native = NO;
    user(^{
        inside = open_menus();
        act_at(view, NSMakePoint(10, 10), UP, 3);
        click_row(0, 1);
    });
    act_at(view, NSMakePoint(10, 10), DOWN, 3);
    ASSERT_EQ(inside, 1);
    ASSERT_TRUE(logged(@[ @"update Sheet", @"open Sheet", @"close Sheet", @"do Two" ]));
    /* the program opens one over the window which waits for the sheet: it can't be a modern one */
    user(^{
        blocked = open_menus();
        native = native_menu() != NULL;
    });
    [NSMenu popUpContextMenu:p.area.menu withEvent:(NSEvent * _Nonnull)nil forView:p.area];
    pump();
    ASSERT_EQ(blocked, 0);
    ASSERT_TRUE(native);
    [p.window endSheet:sheet];
    pump();
    end_program(p);
}

static void test_context_in_a_popover(void) {
    Program p = make_program(YES);
    NSPopover *popover = [NSPopover new];
    popover.behavior = NSPopoverBehaviorTransient;
    NSViewController *controller = [NSViewController new];
    CRContextTestView *view = [[CRContextTestView alloc] initWithFrame:NSMakeRect(0, 0, 160, 80)];
    view.menu = make_menu(@"Popover", p.target);
    controller.view = view;
    popover.contentSize = NSMakeSize(160, 80);
    popover.contentViewController = controller;
    [popover showRelativeToRect:NSMakeRect(100, 200, 10, 10) ofView:p.window.contentView preferredEdge:NSRectEdgeMaxY];
    pump();
    ASSERT_TRUE(popover.shown);
    __block int inside = 0;
    user(^{
        inside = open_menus();
        act_at(view, NSMakePoint(10, 10), UP, 3);
        click_row(0, 1);
    });
    act_at(view, NSMakePoint(10, 10), DOWN, 3);
    ASSERT_EQ(inside, 1);
    ASSERT_TRUE(logged(@[ @"update Popover", @"open Popover", @"close Popover", @"do Two" ]));
    ASSERT_TRUE(popover.shown); /* choosing from its menu is no click outside of it */
    [popover close];
    pump();
    end_program(p);
}

/* --- Pop-up buttons --- */

static GtkWidget *combo_of(Program p) { return _cr_gtk_test_find_type([p.popup _gtkWidget], GTK_TYPE_COMBO_BOX); }

static void find_toggle_cb(GtkWidget *w, gpointer data) {
    GtkWidget **found = data;
    if (GTK_IS_TOGGLE_BUTTON(w)) *found = w;
    else if (GTK_IS_CONTAINER(w)) gtk_container_forall(GTK_CONTAINER(w), find_toggle_cb, data);
}

/* The part of the combo box which is pressed */
static GtkWidget *toggle_of(Program p) {
    GtkWidget *found = NULL;
    find_toggle_cb(combo_of(p), &found);
    return found;
}

static void press_popup(Program p, Act act) { act_on(toggle_of(p), NSMakePoint(30, 10), act, 1); }

static BOOL popup_is_pressed(Program p) { return gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(toggle_of(p))); }

static void test_context_popup_button(void) {
    Program p = make_program(YES);
    p.popup.menu.title = @"List";
    p.popup.menu.delegate = p.target;
    __block NSString *rows = nil;
    __block int highlighted = -2, focused = -2, x = 0, y = 0, stays = 0;
    __block double width = 0;
    __block BOOL pressed = NO, native = YES;
    [g_told removeAllObjects];
    user(^{
        _CRModernMenuView *view = menu_view(0);
        rows = rows_of(0);
        highlighted = (int)view.highlightedRow;
        focused = (int)view.focusedRow;
        width = view.menuRect.size.width;
        pressed = popup_is_pressed(p);
        native = native_menu() != NULL;
        gdk_window_get_origin(gtk_widget_get_window([view.window _gtkWindowWidget]), &x, &y);
        x += (int)view.menuRect.origin.x;
        y += (int)view.menuRect.origin.y;
        press_popup(p, UP);
        stays = open_menus();
        click_row(0, 3);
    });
    press_popup(p, DOWN);
    ASSERT_STR_EQ(rows.UTF8String, "Red,*Green,!Blue,Black");
    ASSERT_EQ(highlighted, 1);
    ASSERT_EQ(focused, -1);
    ASSERT_TRUE(width >= 240.0);
    ASSERT_TRUE(pressed && !native);
    ASSERT_EQ(stays, 1);
    int wx, wy, bx, by;
    GtkWidget *top = [p.window _gtkWindowWidget], *button = [p.popup _gtkWidget];
    gdk_window_get_origin(gtk_widget_get_window(top), &wx, &wy);
    gtk_widget_translate_coordinates(button, top, 0, gtk_widget_get_allocated_height(button), &bx, &by);
    ASSERT_EQ(x, wx + bx);
    ASSERT_EQ(y, wy + by);
    ASSERT_TRUE(logged(@[ @"update List", @"open List", @"close List", @"chose Black" ]));
    ASSERT_EQ((int)p.popup.indexOfSelectedItem, 3);
    ASSERT_TRUE(!popup_is_pressed(p));
    pump();
    ASSERT_TRUE(logged(@[]));
    ASSERT_TRUE(!popup_is_pressed(p) && native_menu() == NULL && open_menus() == 0);
    /* the selected one again is no change, and a dismissed list neither */
    user(^{ press_popup(p, UP); click_row(0, 3); });
    press_popup(p, DOWN);
    pump();
    user(^{ press_popup(p, UP); key(p.window, GDK_KEY_Escape); });
    press_popup(p, DOWN);
    pump();
    ASSERT_TRUE(logged(@[ @"update List", @"open List", @"close List", @"update List", @"open List", @"close List" ]));
    ASSERT_EQ((int)p.popup.indexOfSelectedItem, 3);
    ASSERT_TRUE(!popup_is_pressed(p));
    end_program(p);
}

/* The list has the size of the font of its menu, else of the button, as in AppKit */
static void test_context_popup_button_font(void) {
    Program p = make_program(YES);
    __block double plain = 0, small = 0, own = 0;
    user(^{ plain = menu_view(0).menuLayout.factor; press_popup(p, UP); });
    press_popup(p, DOWN);
    pump();
    p.popup.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    user(^{ small = menu_view(0).menuLayout.factor; press_popup(p, UP); });
    press_popup(p, DOWN);
    pump();
    p.popup.menu.font = [NSFont systemFontOfSize:26.0];
    user(^{ own = menu_view(0).menuLayout.factor; press_popup(p, UP); });
    press_popup(p, DOWN);
    pump();
    ASSERT_DOUBLE_EQ(plain, 1.0, 0.001);
    ASSERT_DOUBLE_EQ(small, 11.0 / 13.0, 0.001);
    ASSERT_DOUBLE_EQ(own, 2.0, 0.001);
    end_program(p);
}

static void test_context_popup_button_press_drag_release(void) {
    Program p = make_program(YES);
    user(^{
        go_to_row(0, 0, 1);
        on_row(0, 0, UP, 1);
    });
    press_popup(p, DOWN);
    ASSERT_TRUE(logged(@[ @"chose Red" ]));
    pump();
    ASSERT_TRUE(!popup_is_pressed(p) && native_menu() == NULL && open_menus() == 0);
    end_program(p);
}

static void test_context_popup_button_by_a_key(void) {
    Program p = make_program(YES);
    __block int focused = -2;
    user(^{
        focused = (int)menu_view(0).focusedRow;
        key(p.window, GDK_KEY_Down); /* over the disabled one */
        key(p.window, GDK_KEY_Return);
    });
    _cr_gtk_test_popup_open(combo_of(p));
    ASSERT_EQ(focused, 1);
    ASSERT_TRUE(logged(@[ @"chose Black" ]));
    ASSERT_TRUE(!popup_is_pressed(p));
    end_program(p);
}

static void test_context_pull_down_button(void) {
    Program p = make_program(YES);
    p.popup.pullsDown = YES;
    pump();
    __block NSString *rows = nil;
    __block int highlighted = -2;
    user(^{
        rows = rows_of(0);
        highlighted = (int)menu_view(0).highlightedRow;
        press_popup(p, UP);
        click_row(0, 0);
    });
    press_popup(p, DOWN);
    ASSERT_STR_EQ(rows.UTF8String, "Green,!Blue,Black");
    ASSERT_EQ(highlighted, -1);
    ASSERT_TRUE(logged(@[ @"chose Green" ]));
    ASSERT_STR_EQ(p.popup.title.UTF8String, "Red"); /* the title is that of the first item */
    end_program(p);
}

/* --- Combo boxes. What they tell and when is the same as with the list of GTK: test_field_editing.m. --- */

/* In the window of the program, with the focus: "1" to "20", of which 5 show at once, and the text "x" */
static NSComboBox *add_combo(Program p) {
    NSComboBox *combo = [[NSComboBox alloc] initWithFrame:NSMakeRect(20, 222, 240, 26)];
    for (int i = 1; i <= 20; i++) [combo addItemWithObjectValue:@(i)];
    combo.stringValue = @"x";
    combo.target = p.target;
    combo.action = @selector(pick:);
    combo.delegate = p.target;
    [p.window.contentView addSubview:combo];
    [p.window makeFirstResponder:combo];
    pump();
    [g_told removeAllObjects];
    return combo;
}

static void press_arrow(NSComboBox *combo, Act act) {
    GtkWidget *entry = [combo _gtkWidget];
    GdkRectangle area;
    gtk_entry_get_icon_area(GTK_ENTRY(entry), GTK_ENTRY_ICON_SECONDARY, &area);
    act_on(entry, NSMakePoint(area.x + area.width / 2, area.y + area.height / 2), act, 1);
}

static NSRect menu_on_screen(int level) {
    _CRModernMenuView *view = menu_view(level);
    if (!view) return NSZeroRect;
    int x, y;
    gdk_window_get_origin(gtk_widget_get_window([view.window _gtkWindowWidget]), &x, &y);
    return NSOffsetRect(view.menuRect, x, y);
}

static NSRect widget_on_screen(NSView *view) {
    GtkWidget *w = [view _gtkWidget], *top = gtk_widget_get_toplevel(w);
    int x, y, ox, oy;
    gdk_window_get_origin(gtk_widget_get_window(top), &ox, &oy);
    gtk_widget_translate_coordinates(w, top, 0, 0, &x, &y);
    return NSMakeRect(ox + x, oy + y, gtk_widget_get_allocated_width(w), gtk_widget_get_allocated_height(w));
}

/* The number of a row which shows as a whole, else -1 */
static int shown_row(int row) {
    _CRModernMenuView *view = menu_view(0);
    NSRect r = [view rectOfRow:row], menu = view.menuRect;
    return NSMinY(r) >= NSMinY(menu) && NSMaxY(r) <= NSMaxY(menu) ? row : -1;
}

/* It is for the menus of the bar: a context menu and the lists of a pop-up button and a combo box stay */
static void test_context_shortcut_of_the_search(void) {
    Program p = make_program(YES);
    NSComboBox *combo = add_combo(p);
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"], *help = [[NSMenu alloc] initWithTitle:@"Help"];
    [main addItemWithTitle:@"Help" action:NULL keyEquivalent:@""].submenu = help;
    add(help, @"Contents", p.target);
    NSApp.mainMenu = main;
    NSApp.helpMenu = help;
    pump();
    for (int which = 0; which < 3; which++) {
        __block NSString *before = nil, *after = nil;
        __block int left = -1;
        user(^{
            if (which == 0) act_at(p.area, NSMakePoint(60, 30), UP, 3);
            else if (which == 1) press_popup(p, UP);
            else press_arrow(combo, UP);
            before = rows_of(0);
            _cr_gtk_test_window_key([p.window _gtkWindowWidget], GDK_KEY_question, 61, GDK_CONTROL_MASK | GDK_SHIFT_MASK);
            after = rows_of(0);
            left = open_menus();
        });
        if (which == 0) act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
        else if (which == 1) press_popup(p, DOWN);
        else press_arrow(combo, DOWN);
        ASSERT_TRUE(before.length > 0);
        ASSERT_STR_EQ(after.UTF8String, before.UTF8String);
        ASSERT_EQ(left, 1);
        pump();
        ASSERT_EQ(open_menus(), 0);
    }
    NSApp.helpMenu = nil;
    NSApp.mainMenu = nil;
    end_program(p);
}

static void test_context_combo_box(void) {
    Program p = make_program(YES);
    NSComboBox *combo = add_combo(p);
    combo.stringValue = @"12";
    __block NSString *rows = nil;
    __block NSRect menu = NSZeroRect;
    __block int highlighted = -2, focused = -2, shown = -2, stays = 0;
    __block double row = 0;
    __block BOOL native = YES;
    user(^{
        rows = rows_of(0);
        menu = menu_on_screen(0);
        row = [menu_view(0) rectOfRow:0].size.height;
        highlighted = (int)menu_view(0).highlightedRow;
        focused = (int)menu_view(0).focusedRow;
        shown = shown_row(11);
        native = native_menu() != NULL;
        press_arrow(combo, UP);
        stays = open_menus();
        go_to_row(0, 10, 0);
        on_row(0, 10, DOWN, 1);
        on_row(0, 10, UP, 1);
    });
    press_arrow(combo, DOWN);
    ASSERT_STR_EQ(rows.UTF8String, "1,2,3,4,5,6,7,8,9,10,11,*12,13,14,15,16,17,18,19,20");
    ASSERT_EQ(highlighted, 11);
    ASSERT_EQ(focused, -1);
    ASSERT_EQ(shown, 11);
    ASSERT_EQ(stays, 1);
    ASSERT_TRUE(!native && native_menu() == NULL && open_menus() == 0);
    /* below the field, as wide, 5 rows high */
    NSRect field = widget_on_screen(combo);
    ASSERT_DOUBLE_EQ(NSMinX(menu), NSMinX(field), 0);
    ASSERT_DOUBLE_EQ(NSMinY(menu), NSMaxY(field), 0);
    ASSERT_DOUBLE_EQ(menu.size.width, field.size.width, 0);
    ASSERT_DOUBLE_EQ(menu.size.height, 5 * row + 6, 0);
    ASSERT_TRUE(logged(@[ @"will open", @"will close", @"selection 10", @"picked 11, 10" ]));
    ASSERT_TRUE(p.window.firstResponder == combo);
    pump();
    ASSERT_TRUE(logged(@[]));
    /* the same one again is only the action, and a dismissed list nothing */
    user(^{ press_arrow(combo, UP); go_to_row(0, 10, 0); on_row(0, 10, DOWN, 1); on_row(0, 10, UP, 1); });
    press_arrow(combo, DOWN);
    ASSERT_TRUE(logged(@[ @"will open", @"will close", @"picked 11, 10" ]));
    pump();
    user(^{ press_arrow(combo, UP); press_arrow(combo, DOWN); press_arrow(combo, UP); });
    press_arrow(combo, DOWN); /* (a press on the arrow closes it) */
    ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
    /* soon after the first press it was a double click as well, which GDK tells after the press */
    GdkRectangle area;
    gtk_entry_get_icon_area(GTK_ENTRY([combo _gtkWidget]), GTK_ENTRY_ICON_SECONDARY, &area);
    user(^{});
    _cr_gtk_test_send_button([combo _gtkWidget], GDK_2BUTTON_PRESS, area.x + area.width / 2, area.y + area.height / 2, 1, 0);
    pump();
    ASSERT_TRUE(logged(@[]));
    ASSERT_EQ(open_menus(), 0);
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "11");
    ASSERT_TRUE(p.window.firstResponder == combo);
    end_program(p);
}

static void test_context_combo_box_by_the_keys(void) {
    Program p = make_program(YES);
    NSComboBox *combo = add_combo(p);
    guint opening[] = { GDK_KEY_Down, GDK_KEY_Up, GDK_KEY_KP_Down };
    for (int i = 0; i < 3; i++) {
        __block int focused = -2, after = -2;
        user(^{
            focused = (int)menu_view(0).focusedRow;
            key(p.window, GDK_KEY_5); /* the list has the keys: its row 5 */
            key(p.window, GDK_KEY_Down);
            after = (int)menu_view(0).focusedRow;
            key(p.window, GDK_KEY_Escape);
        });
        _cr_gtk_test_window_key([p.window _gtkWindowWidget], opening[i], 0, i == 0 ? GDK_MOD1_MASK : 0);
        ASSERT_EQ(focused, -1); /* no item has the text of the field */
        ASSERT_EQ(after, 5);
        ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
        ASSERT_STR_EQ(combo.stringValue.UTF8String, "x");
        ASSERT_TRUE(p.window.firstResponder == combo);
        pump();
    }
    /* what is chosen can always be seen */
    combo.stringValue = @"2";
    __block int first = -2, page = -2, last = -2, lastShown = -2;
    user(^{
        first = (int)menu_view(0).focusedRow;
        key(p.window, GDK_KEY_Page_Down);
        page = (int)menu_view(0).focusedRow;
        key(p.window, GDK_KEY_End);
        last = (int)menu_view(0).focusedRow;
        lastShown = shown_row(19);
        key(p.window, GDK_KEY_Return);
    });
    key(p.window, GDK_KEY_Down);
    ASSERT_EQ(first, 1);
    ASSERT_EQ(page, 5);
    ASSERT_EQ(last, 19);
    ASSERT_EQ(lastShown, 19);
    ASSERT_TRUE(logged(@[ @"will open", @"will close", @"selection 19", @"picked 20, 19" ]));
    pump();
    /* the field goes on */
    [p.window makeFirstResponder:combo];
    key(p.window, GDK_KEY_End);
    key(p.window, GDK_KEY_7);
    pump();
    ASSERT_TRUE([combo.stringValue hasSuffix:@"7"]);
    end_program(p);
}

static void test_context_combo_box_whose_items_change(void) {
    Program p = make_program(YES);
    NSComboBox *combo = add_combo(p);
    /* the delegate fills it; all items show when there are few, or when it is asked for */
    [combo removeAllItems];
    p.target.onAction = ^{ [combo addItemsWithObjectValues:@[ @"One", @"Two", @"Three" ]]; };
    __block NSString *rows = nil;
    __block double scrolls = -1;
    user(^{
        rows = rows_of(0);
        scrolls = menu_view(0).menuLayout.maximumScrollOffset;
        /* they move while the list is open */
        [combo insertItemWithObjectValue:@"Zero" atIndex:0];
        press_arrow(combo, UP);
        click_row(0, 2);
    });
    press_arrow(combo, DOWN);
    ASSERT_STR_EQ(rows.UTF8String, "One,Two,Three");
    ASSERT_DOUBLE_EQ(scrolls, 0, 0);
    ASSERT_TRUE(logged(@[ @"will open", @"will close", @"selection 3", @"picked Three, 3" ]));
    pump();
    p.target.onAction = nil;
    /* or go */
    user(^{ press_arrow(combo, UP); [combo removeAllItems]; click_row(0, 0); });
    press_arrow(combo, DOWN);
    ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
    pump();
    /* there are none: no list */
    press_arrow(combo, DOWN);
    press_arrow(combo, UP);
    pump();
    ASSERT_EQ(open_menus(), 0);
    ASSERT_TRUE(native_menu() == NULL);
    ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
    for (int i = 1; i <= 7; i++) [combo addItemWithObjectValue:@(i)];
    combo.numberOfVisibleItems = 0;
    user(^{ scrolls = menu_view(0).menuLayout.maximumScrollOffset; press_arrow(combo, UP); });
    press_arrow(combo, DOWN);
    ASSERT_DOUBLE_EQ(scrolls, 0, 0);
    pump();
    [g_told removeAllObjects];
    combo.enabled = NO;
    pump();
    press_arrow(combo, DOWN);
    press_arrow(combo, UP);
    pump();
    ASSERT_TRUE(logged(@[]));
    end_program(p);
}

/* Without the room for it below the field it is above */
static void test_context_combo_box_at_the_bottom_of_the_screen(void) {
    Program p = make_program(YES);
    NSComboBox *combo = add_combo(p);
    GdkRectangle screen;
    gdk_monitor_get_workarea(gdk_display_get_monitor(gdk_display_get_default(), 0), &screen);
    gtk_window_move(GTK_WINDOW([p.window _gtkWindowWidget]), screen.x + 50, screen.y + screen.height - 150);
    pump();
    __block NSRect menu = NSZeroRect;
    user(^{ menu = menu_on_screen(0); press_arrow(combo, UP); });
    press_arrow(combo, DOWN);
    ASSERT_TRUE(menu.size.height > 100);
    ASSERT_DOUBLE_EQ(NSMaxY(menu), NSMinY(widget_on_screen(combo)), 0);
    end_program(p);
}

static void test_context_combo_box_switched_off(void) {
    Program p = make_program(NO);
    NSComboBox *combo = add_combo(p);
    key(p.window, GDK_KEY_Down);
    pump();
    ASSERT_TRUE(native_menu() != NULL);
    ASSERT_EQ(open_menus(), 0);
    if (native_menu()) gtk_menu_shell_deactivate(GTK_MENU_SHELL(native_menu()));
    pump();
    ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "x");
    end_program(p);
}

/* --- Text --- */

static NSPasteboard *board_with(NSString *string) {
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    [board setString:string forType:NSPasteboardTypeString];
    return board;
}

static void test_context_menu_of_a_text_field(void) {
    Program p = make_program(YES);
    NSPasteboard *board = board_with(@"pasted");
    __block NSString *rows = nil;
    __block BOOL native = YES;
    NSPoint at = NSMakePoint(20, 10);
    /* (a window which has just opened has the text of its first field selected) */
    [p.window makeFirstResponder:p.area];
    gtk_editable_select_region(GTK_EDITABLE([p.field _gtkWidget]), 0, 0);
    user(^{
        rows = rows_of(0);
        native = native_menu() != NULL;
        act_at(p.field, at, UP, 3);
        click_row(0, 5);
    });
    act_at(p.field, at, DOWN, 3);
    ASSERT_STR_EQ(rows.UTF8String, "!Cut,!Copy,Paste,!Delete,-,Select All,Insert Emoji");
    ASSERT_TRUE(!native);
    pump();
    ASSERT_TRUE(native_menu() == NULL);
    /* the click gave it the focus, and the command selected the text, which can be cut now */
    ASSERT_TRUE(gtk_window_get_focus(GTK_WINDOW([p.window _gtkWindowWidget])) == [p.field _gtkWidget]);
    user(^{
        rows = rows_of(0);
        act_at(p.field, at, UP, 3);
        click_row(0, 0);
    });
    act_at(p.field, at, DOWN, 3);
    ASSERT_STR_EQ(rows.UTF8String, "Cut,Copy,Paste,Delete,-,Select All,Insert Emoji");
    pump();
    ASSERT_STR_EQ(p.field.stringValue.UTF8String, "");
    ASSERT_STR_EQ([board stringForType:NSPasteboardTypeString].UTF8String, "some words");
    user(^{
        act_at(p.field, at, UP, 3);
        click_row(0, 2);
    });
    act_at(p.field, at, DOWN, 3);
    pump();
    ASSERT_STR_EQ(p.field.stringValue.UTF8String, "some words");
    end_program(p);
}

static void test_context_menu_of_a_text_view(void) {
    Program p = make_program(YES);
    board_with(@"pasted");
    __block NSString *rows = nil;
    user(^{
        rows = rows_of(0);
        act_at(p.text, NSMakePoint(200, 60), UP, 3);
        click_row(0, 5);
    });
    act_at(p.text, NSMakePoint(200, 60), DOWN, 3);
    ASSERT_STR_EQ(rows.UTF8String, "!Cut,!Copy,Paste,!Delete,-,Select All,Insert Emoji");
    ASSERT_EQ((int)p.text.selectedRange.length, 10);
    /* the keys for it: at the caret, the first command which is possible has the focus frame */
    __block int focused = -2;
    user(^{
        rows = rows_of(0);
        focused = (int)menu_view(0).focusedRow;
        for (int i = 0; i < 3; i++) key(p.window, GDK_KEY_Up);
        key(p.window, GDK_KEY_Return);
    });
    _cr_gtk_test_window_key([p.window _gtkWindowWidget], GDK_KEY_F10, 0, GDK_SHIFT_MASK);
    ASSERT_STR_EQ(rows.UTF8String, "Cut,Copy,Paste,Delete,-,Select All,Insert Emoji");
    ASSERT_EQ(focused, 0);
    ASSERT_STR_EQ(p.text.string.UTF8String, "");
    pump();
    ASSERT_TRUE(native_menu() == NULL);
    end_program(p);
}

/* Text which can't be edited can be copied; a password can't */
static void test_context_menu_of_other_text(void) {
    Program p = make_program(YES);
    board_with(@"pasted");
    p.text.editable = NO;
    [p.text selectAll:nil];
    __block NSString *rows = nil;
    user(^{ rows = rows_of(0); });
    click(p.text, NSMakePoint(200, 60), 3);
    pump();
    ASSERT_STR_EQ(rows.UTF8String, "!Cut,Copy,!Paste,!Delete,-,Select All");
    NSSecureTextField *secret = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(280, 220, 110, 24)];
    secret.stringValue = @"secret";
    [p.window.contentView addSubview:secret];
    pump();
    [secret selectText:nil];
    user(^{ rows = rows_of(0); });
    click(secret, NSMakePoint(20, 10), 3);
    pump();
    ASSERT_STR_EQ(rows.UTF8String, "!Cut,!Copy,Paste,Delete,-,Select All");
    end_program(p);
}

/* In the place of the picker of GTK */
static void emoji_cb(GtkWidget *text, gpointer data) {
    [g_told addObject:(__bridge NSString *)data];
    if ([_CRPopupSession currentSession]) [g_told addObject:@"(a session is open)"];
    g_signal_stop_emission_by_name(text, "insert-emoji");
}

/* The last command opens GTK's picker at the text, once the menu is gone. Not in a text which wants no emoji. */
static void test_context_insert_emoji(void) {
    Program p = make_program(YES);
    GtkWidget *entry = [p.field _gtkWidget], *text = [p.text _gtkWidget];
    g_signal_connect(entry, "insert-emoji", G_CALLBACK(emoji_cb), (__bridge void *)@"field");
    g_signal_connect(text, "insert-emoji", G_CALLBACK(emoji_cb), (__bridge void *)@"text");
    user(^{
        act_at(p.field, NSMakePoint(20, 10), UP, 3);
        click_row(0, 6);
    });
    act_at(p.field, NSMakePoint(20, 10), DOWN, 3);
    pump();
    ASSERT_TRUE(logged(@[ @"field" ]));
    user(^{
        act_at(p.text, NSMakePoint(200, 60), UP, 3);
        click_row(0, 6);
    });
    act_at(p.text, NSMakePoint(200, 60), DOWN, 3);
    pump();
    ASSERT_TRUE(logged(@[ @"text" ]));

    __block NSString *rows = nil;
    gtk_entry_set_input_hints(GTK_ENTRY(entry), GTK_INPUT_HINT_NO_EMOJI);
    user(^{ rows = rows_of(0); });
    click(p.field, NSMakePoint(20, 10), 3);
    pump();
    ASSERT_TRUE([rows hasSuffix:@"Select All"]);
    gtk_text_view_set_input_hints(GTK_TEXT_VIEW(text), GTK_INPUT_HINT_NO_EMOJI);
    user(^{ rows = rows_of(0); });
    click(p.text, NSMakePoint(200, 60), 3);
    pump();
    ASSERT_TRUE([rows hasSuffix:@"Select All"]);
    end_program(p);
}

/* --- Switched off --- */

static void test_context_switched_off(void) {
    Program p = make_program(NO);
    __block int modern = -1;
    __block BOOL native = NO;
    user(^{
        modern = open_menus();
        native = native_menu() != NULL;
    });
    act_at(p.area, NSMakePoint(60, 30), DOWN, 3);
    act_at(p.area, NSMakePoint(60, 30), UP, 3);
    ASSERT_EQ(modern, 0);
    ASSERT_TRUE(native);
    ASSERT_TRUE(logged(@[ @"update Area", @"open Area", @"update More", @"close Area" ])); /* (GTK's submenus are built at once) */
    pump();
    GtkWidget *combo = combo_of(p);
    _cr_gtk_test_popup_open(combo);
    pump();
    ASSERT_TRUE(_cr_gtk_test_popup_showing(combo));
    ASSERT_EQ(open_menus(), 0);
    _cr_gtk_test_popup_close(combo);
    pump();
    act_at(p.field, NSMakePoint(20, 10), DOWN, 3);
    pump();
    native = native_menu() != NULL;
    if (native) gtk_menu_shell_deactivate(GTK_MENU_SHELL(native_menu()));
    act_at(p.field, NSMakePoint(20, 10), UP, 3);
    pump();
    ASSERT_TRUE(native);
    ASSERT_EQ(open_menus(), 0);
    end_program(p);
}

#else

static void test_context_stays_native(void) {
    _CRModernMenuResetForTests(-1);
    CRSetModernMenusEnabled(YES);
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 26) pullsDown:NO];
    [popup addItemWithTitle:@"One"];
    ASSERT_TRUE(!_CRTextMenuShow(view, NSZeroRect, CRPopupSideBelow, 0));
    ASSERT_TRUE(![popup _showModernMenu:0]);
    pump();
    _CRModernMenuResetForTests(-1);
}

static int labels_shown(GtkWidget *w, const char *title) {
    if (!gtk_widget_get_visible(w)) return 0;
    int n = GTK_IS_LABEL(w) && strcmp(gtk_label_get_text(GTK_LABEL(w)), title) == 0;
    for (GtkWidget *c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c)) n += labels_shown(c, title);
    return n;
}

/* How often GTK's own menu of a text has "Insert Emoji"; -1: the menu did not open */
static int emoji_items(NSView *view) {
    GtkWidget *text = _cr_gtk_edit_target([view _gtkWidget]);
    gtk_widget_activate_action(text, "menu.popup", NULL);
    pump();
    int n = -1;
    for (GtkWidget *c = gtk_widget_get_first_child(text); c; c = gtk_widget_get_next_sibling(c)) {
        if (!GTK_IS_POPOVER_MENU(c) || !gtk_widget_get_visible(c)) continue;
        n = labels_shown(c, "Select All") == 1 ? labels_shown(c, "Insert Emoji") : -1;
        gtk_popover_popdown(GTK_POPOVER(c));
    }
    pump();
    return n;
}

/* Whether the command opens GTK's picker at the text (which is closed again) */
static BOOL opens_picker(NSView *view) {
    BOOL open = NO;
    _crb_edit_perform([view _peer], @selector(_insertEmoji:));
    pump();
    GtkWidget *text = _cr_gtk_edit_target([view _gtkWidget]);
    for (GtkWidget *c = gtk_widget_get_first_child(text); c; c = gtk_widget_get_next_sibling(c)) {
        if (!GTK_IS_EMOJI_CHOOSER(c) || !gtk_widget_get_visible(c)) continue;
        open = YES;
        gtk_popover_popdown(GTK_POPOVER(c));
    }
    pump();
    return open;
}

/* GTK's menu has the command itself, where the text can take an emoji */
static void test_context_insert_emoji(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 300)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 250, 200, 30)];
    NSSecureTextField *secret = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(20, 210, 200, 30)];
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(20, 20, 300, 100)];
    for (NSView *view in @[ field, secret, text ]) [window.contentView addSubview:view];
    render_make_key(window);
    pump();
    ASSERT_EQ(emoji_items(field), 1);
    ASSERT_EQ(emoji_items(text), 1);
    ASSERT_EQ(emoji_items(secret), 0);
    text.editable = NO;
    ASSERT_EQ(emoji_items(text), 0);
    text.editable = YES;
    ASSERT_TRUE(opens_picker(field));
    ASSERT_TRUE(opens_picker(text));
    ASSERT_TRUE(!opens_picker(secret));
    [window close];
    pump();
}

#endif /* CR_GTK == 3 */

/* What the toolkit calls the commands of a text, with the access key */
static void test_context_titles_of_the_text_commands(void) {
    ASSERT_STR_EQ(_crb_edit_title(@selector(cut:)).UTF8String, "Cu&t");
    ASSERT_STR_EQ(_crb_edit_title(@selector(selectAll:)).UTF8String, "Select &All");
    ASSERT_STR_EQ(_crb_edit_title(@selector(_insertEmoji:)).UTF8String, "Insert &Emoji");
    ASSERT_TRUE(_crb_edit_title(@selector(undo:)) == nil);
}

void run_modern_context_tests(void) {
    RUN_TEST(test_context_titles_of_the_text_commands);
#if CR_GTK == 3
    alarm(60); /* a menu which does not close would keep the program for ever */
    RUN_TEST(test_context_opens_at_the_pointer);
    RUN_TEST(test_context_press_drag_release);
    RUN_TEST(test_context_release_on_another_row);
    RUN_TEST(test_context_release_outside);
    RUN_TEST(test_context_key_equivalent_of_the_main_menu);
    RUN_TEST(test_context_alternate_item);
    RUN_TEST(test_context_submenu);
    RUN_TEST(test_context_submenu_is_in_line);
    RUN_TEST(test_context_is_dismissed);
    RUN_TEST(test_context_opens_again_elsewhere);
    RUN_TEST(test_context_opens_again_in_another_window);
    RUN_TEST(test_context_again_by_a_quick_click);
    RUN_TEST(test_context_by_a_key);
    RUN_TEST(test_context_near_the_edges);
    RUN_TEST(test_context_menu_of_a_field_is_the_only_one);
    RUN_TEST(test_context_opened_while_another_is_open);
    RUN_TEST(test_context_whose_view_or_window_goes_away);
    RUN_TEST(test_context_in_a_modal_session);
    RUN_TEST(test_context_in_a_sheet_and_over_a_blocked_window);
    RUN_TEST(test_context_in_a_popover);
    RUN_TEST(test_context_popup_button);
    RUN_TEST(test_context_popup_button_font);
    RUN_TEST(test_context_popup_button_press_drag_release);
    RUN_TEST(test_context_popup_button_by_a_key);
    RUN_TEST(test_context_pull_down_button);
    RUN_TEST(test_context_shortcut_of_the_search);
    RUN_TEST(test_context_combo_box);
    RUN_TEST(test_context_combo_box_by_the_keys);
    RUN_TEST(test_context_combo_box_whose_items_change);
    RUN_TEST(test_context_combo_box_at_the_bottom_of_the_screen);
    RUN_TEST(test_context_combo_box_switched_off);
    RUN_TEST(test_context_menu_of_a_text_field);
    RUN_TEST(test_context_menu_of_a_text_view);
    RUN_TEST(test_context_menu_of_other_text);
    RUN_TEST(test_context_insert_emoji);
    RUN_TEST(test_context_switched_off);
    alarm(0);
#else
    RUN_TEST(test_context_stays_native);
    RUN_TEST(test_context_insert_emoji);
#endif
}
