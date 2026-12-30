/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The keyboard focus of the controls as the users of Linux and Windows know it (macOS does so only with its setting
 * "Keyboard navigation"): Tab and Shift+Tab reach every control which is enabled, a group of radio buttons and the
 * segments of a control which selects one of them are one stop each, the arrow keys change what has the focus, Space
 * presses it. Return presses the focused button, else the default button. As in AppKit a click on such a control does not
 * take the focus from the view which has it, a window which is shown does not give the focus to a button, and the buttons
 * of a toolbar are no stops (except those which select their item, as tabs do).
 * The same tests run on every backend, with keys as each of them gets them. Suite "focuschain" (--suite=focuschain).
 */
#import <Cocoa/Cocoa.h>
#import "render_view.h"
#import "test_harness.h"
#import <objc/runtime.h>
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#include <windows.h>
#include "win32/quiet_pump.h"
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#import "gtk_test_helpers.h"
#endif

static void pump(void) {
#ifdef _WIN32
    cr_test_pump_until_quiet(50);
#else
    cr_test_pump_steps_until_quiet(50, 1000);
#endif
}

/* --- Keys --- */

#ifdef _WIN32
#define FC_KEY(name, virtualKey, keyval) FC_##name = virtualKey
#else
#define FC_KEY(name, virtualKey, keyval) FC_##name = keyval
#endif
enum {
    FC_KEY(Tab, VK_TAB, GDK_KEY_Tab), FC_KEY(Return, VK_RETURN, GDK_KEY_Return), FC_KEY(Space, VK_SPACE, GDK_KEY_space),
    FC_KEY(Left, VK_LEFT, GDK_KEY_Left), FC_KEY(Right, VK_RIGHT, GDK_KEY_Right), FC_KEY(Up, VK_UP, GDK_KEY_Up),
    FC_KEY(Down, VK_DOWN, GDK_KEY_Down),
};

/* A key goes down and up in the window, where the keyboard focus is */
static void press(NSWindow *window, unsigned key, BOOL shift) {
#ifdef _WIN32
    BYTE state[256] = { 0 };
    if (shift) state[VK_SHIFT] = 0x80;
    SetKeyboardState(state);
    /* (the system may have made another window the active one: the keys go to the peer all the same) */
    _CRWin32Window *w = _cr_win32_window_peer(window);
    HWND hwnd = w->focus && w->focus->hwnd ? w->focus->hwnd : w->hwnd;
    BOOL extended = key == VK_LEFT || key == VK_RIGHT || key == VK_UP || key == VK_DOWN;
    LPARAM lparam = 1 | (LPARAM)(MapVirtualKeyW(key, MAPVK_VK_TO_VSC) << 16) | (extended ? 1 << 24 : 0);
    PostMessageW(hwnd, WM_KEYDOWN, key, lparam);
    PostMessageW(hwnd, WM_KEYUP, key, lparam | (LPARAM)0xC0000000);
    pump();
    memset(state, 0, sizeof(state));
    SetKeyboardState(state);
#else
#if CR_GTK == 4
    /* (the keys of the tests do not reach the shortcuts of a GTK 4 window) */
    if (key == FC_Tab) {
        if (shift) [window selectPreviousKeyView:nil];
        else [window selectNextKeyView:nil];
        pump();
        return;
    }
#endif
    if (key == FC_Tab && shift) key = GDK_KEY_ISO_Left_Tab;
    _cr_gtk_test_window_key([window _gtkWindowWidget], key, 0, shift ? GDK_SHIFT_MASK : 0);
    /* (GTK shows a button pressed for a moment before it is clicked) */
    for (int i = 0; i < 6; i++) pump();
#endif
}

/* Whether the keys of the tests reach the native controls */
static BOOL keys_reach_controls(void) {
#if !defined(_WIN32) && CR_GTK == 4
    return NO;
#else
    return YES;
#endif
}

/* --- The window --- */

@interface FCTarget : NSObject {
@public
    int actions;
    id sender;
}
@end
@implementation FCTarget
- (void)act:(id)from {
    actions++;
    sender = from;
}
- (void)choose:(id)from { [self act:from]; }
@end

@interface FCView : NSView
@end
@implementation FCView
- (BOOL)acceptsFirstResponder { return YES; }
@end

/* A view which the keyboard may focus and a click must not: it sees the click in -[NSApp currentEvent] */
@interface FCKeyboardOnlyView : NSView
@end
@implementation FCKeyboardOnlyView
- (BOOL)acceptsFirstResponder { return NSApp.currentEvent.type != NSEventTypeLeftMouseDown; }
@end

static NSWindow *new_window(void) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 440)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 440)];
    return window;
}

/* One view below the other */
static void stack(NSWindow *window, NSArray<NSView *> *views) {
    CGFloat y = 400;
    for (NSView *view in views) {
        view.frame = NSMakeRect(20, y, 200, 26);
        [window.contentView addSubview:view];
        y -= 34;
    }
}

typedef struct {
    __unsafe_unretained NSTextField *field;
    __unsafe_unretained NSButton *button, *disabled, *check, *one, *two, *three;
    __unsafe_unretained NSPopUpButton *popup;
    __unsafe_unretained NSSegmentedControl *segments;
    __unsafe_unretained NSSlider *slider;
    __unsafe_unretained NSColorWell *well;
    __unsafe_unretained FCView *view;
} FCControls;

static FCControls controls(NSWindow *window, FCTarget *target) {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    NSButton *button = [NSButton buttonWithTitle:@"Push" target:target action:@selector(act:)];
    NSButton *disabled = [NSButton buttonWithTitle:@"Disabled" target:target action:@selector(act:)];
    disabled.enabled = NO;
    NSButton *check = [NSButton checkboxWithTitle:@"Check" target:target action:@selector(act:)];
    NSButton *one = [NSButton radioButtonWithTitle:@"One" target:target action:@selector(choose:)];
    NSButton *two = [NSButton radioButtonWithTitle:@"Two" target:target action:@selector(choose:)];
    NSButton *three = [NSButton radioButtonWithTitle:@"Three" target:target action:@selector(choose:)];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [popup addItemsWithTitles:@[ @"First", @"Second", @"Third" ]];
    popup.target = target;
    popup.action = @selector(act:);
    NSSegmentedControl *segments = [NSSegmentedControl segmentedControlWithLabels:@[ @"A", @"B", @"C" ]
                                                                     trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                           target:target
                                                                           action:@selector(act:)];
    NSSlider *slider = [NSSlider sliderWithValue:50 minValue:0 maxValue:100 target:target action:@selector(act:)];
    NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSZeroRect];
    FCView *view = [[FCView alloc] initWithFrame:NSZeroRect];
    stack(window, @[ field, button, disabled, check, one, two, three, popup, segments, slider, well, view ]);
    two.state = NSControlStateValueOn;
    segments.selectedSegment = 1;
    return (FCControls){ field, button, disabled, check, one, two, three, popup, segments, slider, well, view };
}

/* --- Tests --- */

static void test_tab_reaches_every_enabled_control(void) {
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init];
    FCControls c = controls(window, target);
    render_make_key(window);
    pump();
    ASSERT_TRUE(window.firstResponder == c.field);
    /* (the group of radio buttons is one stop: the one which is on) */
    NSArray *order = @[ c.field, c.button, c.check, c.two, c.popup, c.segments, c.slider, c.well, c.view ];
    for (NSUInteger i = 1; i <= order.count; i++) {
        press(window, FC_Tab, NO);
        NSView *expected = order[i % order.count];
        if (window.firstResponder != expected) {
            printf("  Tab %d: %s instead of %s\n", (int)i, class_getName([window.firstResponder class]),
                   class_getName([expected class]));
        }
        ASSERT_TRUE(window.firstResponder == expected);
    }
    for (NSUInteger i = order.count - 1; i > 0; i--) {
        press(window, FC_Tab, YES);
        ASSERT_TRUE(window.firstResponder == order[i]);
    }
    ASSERT_EQ(target->actions, 0);
    ASSERT_EQ(c.segments.selectedSegment, 1);
    ASSERT_EQ(c.two.state, NSControlStateValueOn);
    [window close];
}

/* Views of one row are reached from left to right, as in AppKit, also when one further to the right is higher and so
   starts a little above the others; a pop-up in a container of its own counts with that container */
static void test_tab_goes_through_a_row_from_left_to_right(void) {
    NSWindow *window = new_window();
    NSView *content = window.contentView;
    NSTextField *above = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 400, 260, 24)];
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(20, 348, 168, 20)];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 130, 20) pullsDown:NO];
    [popup addItemWithTitle:@"First"];
    NSButton *inner = [NSButton buttonWithTitle:@"I" target:nil action:NULL];
    inner.frame = NSMakeRect(138, 0, 30, 20);
    NSButton *higher = [NSButton buttonWithTitle:@"Higher" target:nil action:NULL];
    higher.frame = NSMakeRect(196, 344, 84, 28);
    NSTextField *below = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 300, 260, 24)];
    [container addSubview:inner];
    [container addSubview:popup];
    for (NSView *view in @[ below, higher, container, above ]) [content addSubview:view];
    render_make_key(window);
    [window makeFirstResponder:above];
    pump();
    NSArray<NSView *> *order = @[ above, popup, inner, higher, below ];
    for (NSUInteger i = 1; i < order.count; i++) {
        press(window, FC_Tab, NO);
        ASSERT_TRUE(window.firstResponder == order[i]);
    }
    for (NSUInteger i = order.count - 1; i > 0; i--) {
        press(window, FC_Tab, YES);
        ASSERT_TRUE(window.firstResponder == order[i - 1]);
    }
    [window close];
}

/* The pixels of the content of the window; on Windows as it is on the screen, since the controls are the system's */
static CRRender picture_of(NSWindow *window) {
#ifdef _WIN32
    CRRender r = { 0, 0, NULL };
    HWND hwnd = _cr_win32_window_hwnd(window);
    RECT client;
    GetClientRect(hwnd, &client);
    r.width = client.right;
    r.height = client.bottom;
    r.pixels = calloc((size_t)r.width * (size_t)r.height, sizeof(unsigned));
    BITMAPINFO info = { .bmiHeader = { sizeof(BITMAPINFOHEADER), r.width, -r.height, 1, 32, BI_RGB, 0, 0, 0, 0, 0 } };
    void *bits = NULL;
    HDC dc = GetDC(hwnd), memory = CreateCompatibleDC(dc);
    HBITMAP bitmap = CreateDIBSection(memory, &info, DIB_RGB_COLORS, &bits, NULL, 0);
    HGDIOBJ old = SelectObject(memory, bitmap);
    BitBlt(memory, 0, 0, r.width, r.height, dc, 0, 0, SRCCOPY);
    GdiFlush();
    for (int i = 0; i < r.width * r.height; i++) r.pixels[i] = ((unsigned *)bits)[i] & 0xffffff;
    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
    ReleaseDC(hwnd, dc);
    return r;
#else
    return render_view(window.contentView);
#endif
}

/* A control which Tab reaches is marked. CR_TEST_SHOTS (a folder): focuschain-<backend>.ppm, a picture in which each of
   them looks as it does with the focus, is written there. */
static void test_the_control_with_the_focus_is_marked(void) {
    render_prepare_colours();
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init];
    FCControls c = controls(window, target);
    render_make_key(window);
    [window makeFirstResponder:c.view];
    pump();
#ifdef _WIN32
    double scale = window.backingScaleFactor;
#else
    double scale = 1;
#if CR_GTK == 4
    gtk_window_set_focus_visible(GTK_WINDOW([window _gtkWindowWidget]), TRUE); /* (as the Tab key does) */
#endif
#endif
    NSView *root = window.contentView;
    CRRender without = picture_of(window), all = picture_of(window);
    ASSERT_TRUE(without.pixels != NULL);
    [window makeFirstResponder:c.field];
    pump();
    NSArray<NSView *> *order = @[ c.button, c.check, c.two, c.popup, c.segments, c.slider, c.well ];
    BOOL marked = YES;
    for (NSView *view in order) {
        press(window, FC_Tab, NO);
        CRRender with = picture_of(window);
        NSRect rect = render_rect_of(root, view, NSInsetRect(view.bounds, -3, -3));
        int changed = 0;
        for (int y = (int)(NSMinY(rect) * scale); y < (int)(NSMaxY(rect) * scale); y++) {
            for (int x = (int)(NSMinX(rect) * scale); x < (int)(NSMaxX(rect) * scale); x++) {
                if (x < 0 || y < 0 || x >= with.width || y >= with.height) continue;
                unsigned p = render_pixel(with, x, y);
                if (p != render_pixel(without, x, y)) changed++;
                all.pixels[(size_t)y * (size_t)all.width + (size_t)x] = p;
            }
        }
        render_free(with);
        if (window.firstResponder != view || changed < 20) {
            printf("  %s: %d pixels changed\n", class_getName([view class]), changed);
            marked = NO;
        }
    }
    const char *folder = getenv("CR_TEST_SHOTS");
    if (folder) {
#ifdef _WIN32
        const char *backend = "win";
#else
        const char *backend = CR_GTK == 3 ? "gtk3" : "gtk4";
#endif
        FILE *file = fopen([NSString stringWithFormat:@"%s/focuschain-%s.ppm", folder, backend].UTF8String, "wb");
        if (file) {
            fprintf(file, "P6\n%d %d\n255\n", all.width, all.height);
            for (int i = 0; i < all.width * all.height; i++) {
                unsigned char rgb[3] = { (unsigned char)(all.pixels[i] >> 16), (unsigned char)(all.pixels[i] >> 8),
                                         (unsigned char)all.pixels[i] };
                fwrite(rgb, 1, 3, file);
            }
            fclose(file);
        }
    }
    render_free(without);
    render_free(all);
    ASSERT_TRUE(marked);
    [window close];
}

#if !defined(_WIN32) && CR_GTK == 3
/* Another theme: the library looks at it 120 ms after it changed, and once more after 500 ms */
static void theme_changed(void) {
    g_object_notify(G_OBJECT(gtk_settings_get_default()), "gtk-theme-name");
    for (int i = 0; i < 16; i++) pump();
}

/* A theme can draw the knob of a slider without a border (Yaru does, with a shadow for its edge). The track is as thick as
   the knob leaves it: it must not vanish, since GTK draws neither its filled part nor the focus on a track of nothing. */
static void test_a_slider_whose_knob_has_no_border_is_marked(void) {
    render_prepare_colours();
    GtkCssProvider *theme = gtk_css_provider_new();
    gtk_css_provider_load_from_data(theme, "scale:not(.marks-after):not(.marks-before) slider { border: none; }", -1, NULL);
    gtk_style_context_add_provider_for_screen(gdk_screen_get_default(), GTK_STYLE_PROVIDER(theme),
                                              GTK_STYLE_PROVIDER_PRIORITY_SETTINGS + 1);
    theme_changed();
    static const NSUInteger sizes[] = { NSControlSizeRegular, NSControlSizeSmall, NSControlSizeMini };
    NSWindow *window = new_window();
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:field];
    for (int i = 0; i < 6; i++) {
        NSSlider *slider = [NSSlider sliderWithValue:50 minValue:0 maxValue:100 target:nil action:NULL];
        slider.controlSize = sizes[i % 3];
        slider.vertical = i >= 3;
        [views addObject:slider];
    }
    stack(window, views);
    for (NSUInteger i = 4; i < views.count; i++) views[i].frame = NSMakeRect(20 + 40 * (CGFloat)i, 20, 20, 200);
    render_make_key(window);
    [window makeFirstResponder:field];
    pump();
    CRRender without = picture_of(window);
    int wrong = 0;
    for (NSUInteger i = 1; i < views.count; i++) {
        [window makeFirstResponder:views[i]];
        press(window, GDK_KEY_Shift_L, NO); /* (GTK shows the focus once a key is used in the window) */
        CRRender with = picture_of(window);
        NSRect rect = render_rect_of(window.contentView, views[i], views[i].bounds);
        int changed = 0, filled = 0;
        for (int y = (int)NSMinY(rect); y < (int)NSMaxY(rect); y++) {
            for (int x = (int)NSMinX(rect); x < (int)NSMaxX(rect); x++) {
                unsigned p = render_pixel(without, x, y);
                if (p != render_pixel(with, x, y)) changed++;
                if ((int)(p & 0xff) - (int)(p >> 16) > 60) filled++; /* (Adwaita's blue) */
            }
        }
        render_free(with);
        printf("    slider %d: %d pixels changed, %d filled\n", (int)i, changed, filled);
        if (changed < 100 || filled < 100) wrong++;
    }
    render_free(without);
    [window close];
    gtk_style_context_remove_provider_for_screen(gdk_screen_get_default(), GTK_STYLE_PROVIDER(theme));
    g_object_unref(theme);
    theme_changed();
    ASSERT_EQ(wrong, 0);
}
#endif

/* A group in which none is on yet, and a control without a selected segment, are reached at their first part */
static void test_tab_reaches_groups_without_a_choice(void) {
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init];
    FCControls c = controls(window, target);
    c.two.state = NSControlStateValueOff;
    c.segments.selectedSegment = -1;
    render_make_key(window);
    [window makeFirstResponder:c.check];
    pump();
    ASSERT_TRUE(window.firstResponder == c.check);
    press(window, FC_Tab, NO);
    ASSERT_TRUE(window.firstResponder == c.one);
    ASSERT_EQ(c.one.state, NSControlStateValueOff); /* the focus alone chooses nothing */
    /* (GTK stops at each button of a group in which none is on) */
    for (int i = 0; i < 3 && window.firstResponder != c.popup; i++) {
        press(window, FC_Tab, NO);
#ifdef _WIN32
        ASSERT_TRUE(window.firstResponder == c.popup);
#endif
    }
    ASSERT_TRUE(window.firstResponder == c.popup);
    press(window, FC_Tab, NO);
    ASSERT_TRUE(window.firstResponder == c.segments);
    ASSERT_EQ(c.segments.selectedSegment, -1);
    ASSERT_EQ(target->actions, 0);
    [window close];
}

#if defined(_WIN32) || CR_GTK == 3
@interface FCRows : NSObject <NSTableViewDataSource> {
@public
    NSInteger rows;
}
@end
@implementation FCRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return rows; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row { return @"Row"; }
@end

/* Where the pictures differ, in the coordinates of the pictures; empty when they are the same */
static NSRect difference(CRRender a, CRRender b) {
    int x0 = a.width, y0 = a.height, x1 = -1, y1 = -1;
    for (int y = 0; y < a.height; y++) {
        for (int x = 0; x < a.width; x++) {
            if (render_pixel(a, x, y) == render_pixel(b, x, y)) continue;
            x0 = MIN(x0, x);
            x1 = MAX(x1, x);
            y0 = MIN(y0, y);
            y1 = MAX(y1, y);
        }
    }
    return x1 < 0 ? NSZeroRect : NSMakeRect(x0, y0, x1 - x0 + 1, y1 - y0 + 1);
}

static NSRect mark_of(NSTableView *table, CRRender without) {
    pump();
    CRRender now = render_view(table);
    NSRect mark = difference(without, now);
    render_free(now);
    return mark;
}

/* A list which gets the focus without a selection has a mark: around the row where the arrow keys begin, around all of it
   if it has no rows. As in the lists of the toolkits, a click shows none, and a selection shows by itself. */
static void test_a_list_without_a_selection_is_marked(void) {
    render_prepare_colours();
    NSWindow *window = new_window();
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 400, 200, 24)];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 20, 280, 360)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 280, 360)];
    table.headerView = nil;
    scroll.documentView = table;
    [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"a"]];
    FCRows *source = [[FCRows alloc] init];
    source->rows = 3;
    table.dataSource = source;
    [window.contentView addSubview:field];
    [window.contentView addSubview:scroll];
    render_make_key(window);
    [window makeFirstResponder:field];
    pump();
    ASSERT_EQ(table.selectedRow, -1);
    CRRender without = render_view(table);
    NSRect row = [table rectOfRow:0];

    /* the program gives it the focus, as a window which opens does: no key was used, no mark */
    [window makeFirstResponder:table];
    ASSERT_TRUE(window.firstResponder == table);
    ASSERT_TRUE(NSIsEmptyRect(mark_of(table, without)));
    [window makeFirstResponder:field];

    press(window, FC_Tab, NO);
    ASSERT_TRUE(window.firstResponder == table);
    NSRect mark = mark_of(table, without);
    ASSERT_TRUE(mark.size.width > row.size.width - 8);
    ASSERT_TRUE(mark.size.height > row.size.height - 8);
    ASSERT_TRUE(NSContainsRect(row, mark));
    ASSERT_EQ(table.selectedRow, -1);

    [window makeFirstResponder:field];
    ASSERT_TRUE(NSIsEmptyRect(mark_of(table, without)));

    /* a click where no row is */
    NSEvent *event = [[NSEvent alloc] init];
    event.type = NSEventTypeLeftMouseDown;
    event.window = window;
    event.clickCount = 1;
    event.locationInWindow = [table convertPoint:NSMakePoint(100, 340) toView:nil];
    [table mouseDown:event];
    ASSERT_TRUE(window.firstResponder == table);
    ASSERT_TRUE(NSIsEmptyRect(mark_of(table, without)));

    /* the selection takes the place of the mark, in the first row */
    press(window, FC_Down, NO);
    ASSERT_EQ(table.selectedRow, 0);
    [window makeFirstResponder:field];
    [table deselectAll:nil];
    ASSERT_TRUE(NSIsEmptyRect(mark_of(table, without)));
    render_free(without);

    source->rows = 0;
    [table reloadData];
    pump();
    without = render_view(table);
    press(window, FC_Tab, NO);
    ASSERT_TRUE(window.firstResponder == table);
    mark = mark_of(table, without);
    ASSERT_TRUE(mark.size.width > 270);
    ASSERT_TRUE(mark.size.height > 350);
    render_free(without);
    [window close];
}
#endif

static void test_space_presses_what_has_the_focus(void) {
    if (!keys_reach_controls()) return;
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init];
    FCControls c = controls(window, target);
    render_make_key(window);
    pump();
    press(window, FC_Tab, NO);
    ASSERT_TRUE(window.firstResponder == c.button);
    press(window, FC_Space, NO);
    ASSERT_EQ(target->actions, 1);
    ASSERT_TRUE(target->sender == c.button);
    press(window, FC_Tab, NO);
    press(window, FC_Space, NO);
    ASSERT_EQ(target->actions, 2);
    ASSERT_EQ(c.check.state, NSControlStateValueOn);
    ASSERT_TRUE(window.firstResponder == c.check);
    [window close];
}

static void test_arrow_keys_change_what_has_the_focus(void) {
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init];
    FCControls c = controls(window, target);
    render_make_key(window);

    /* segments: the next one is chosen, with an action; at the end nothing happens */
    [window makeFirstResponder:c.segments];
    pump();
    press(window, FC_Right, NO);
    ASSERT_EQ(c.segments.selectedSegment, 2);
    ASSERT_EQ(target->actions, 1);
    ASSERT_TRUE(target->sender == c.segments);
    press(window, FC_Right, NO);
    ASSERT_EQ(c.segments.selectedSegment, 2);
    ASSERT_EQ(target->actions, 1);
    [c.segments setEnabled:NO forSegment:1]; /* one which is disabled is left out */
    press(window, FC_Left, NO);
    ASSERT_EQ(c.segments.selectedSegment, 0);
    ASSERT_EQ(target->actions, 2);
    ASSERT_TRUE(window.firstResponder == c.segments);
    if (!keys_reach_controls()) {
        [window close];
        return;
    }

    target->actions = 0;
    [window makeFirstResponder:c.slider];
    pump();
    double before = c.slider.doubleValue;
    press(window, FC_Right, NO);
    ASSERT_DOUBLE_EQ(c.slider.doubleValue, before + 1, 0.01);
    ASSERT_EQ(target->actions, 1);
    press(window, FC_Left, NO);
    press(window, FC_Left, NO);
    ASSERT_DOUBLE_EQ(c.slider.doubleValue, before - 1, 0.01);
    ASSERT_TRUE(window.firstResponder == c.slider);

    target->actions = 0;
    [window makeFirstResponder:c.popup];
    pump();
    press(window, FC_Down, NO);
    ASSERT_EQ(c.popup.indexOfSelectedItem, 1);
    ASSERT_EQ(target->actions, 1);
    press(window, FC_Up, NO);
    ASSERT_EQ(c.popup.indexOfSelectedItem, 0);
    ASSERT_TRUE(window.firstResponder == c.popup);

    /* radio buttons: the next one gets the focus and is chosen */
    target->actions = 0;
    [window makeFirstResponder:c.two];
    pump();
    press(window, FC_Down, NO);
    ASSERT_TRUE(window.firstResponder == c.three);
    ASSERT_EQ(c.three.state, NSControlStateValueOn);
    ASSERT_EQ(c.two.state, NSControlStateValueOff);
    ASSERT_EQ(target->actions, 1);
    ASSERT_TRUE(target->sender == c.three);
    press(window, FC_Up, NO);
    press(window, FC_Up, NO);
    ASSERT_TRUE(window.firstResponder == c.one);
    ASSERT_EQ(c.one.state, NSControlStateValueOn);
    ASSERT_EQ(target->actions, 3);
    [window close];
}

/* The segments of a control which works as a row of buttons: the arrow keys only go to the next one */
static void test_arrow_keys_do_not_press_momentary_segments(void) {
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init];
    NSSegmentedControl *segments = [NSSegmentedControl segmentedControlWithLabels:@[ @"+", @"-" ]
                                                                     trackingMode:NSSegmentSwitchTrackingMomentary
                                                                           target:target
                                                                           action:@selector(act:)];
    stack(window, @[ segments ]);
    render_make_key(window);
    [window makeFirstResponder:segments];
    pump();
    press(window, FC_Right, NO);
    ASSERT_EQ(target->actions, 0);
    ASSERT_TRUE(window.firstResponder == segments);
    if (keys_reach_controls()) {
        press(window, FC_Space, NO);
        ASSERT_EQ(target->actions, 1);
        ASSERT_EQ(segments.selectedSegment, 1);
    }
    [window close];
}

/* The step of a slider with a small range is a part of it, not a whole number */
static void test_arrow_keys_move_a_slider_in_its_range(void) {
    if (!keys_reach_controls()) return;
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init];
    NSSlider *small = [NSSlider sliderWithValue:0.5 minValue:0 maxValue:1 target:target action:@selector(act:)];
    NSSlider *middle = [NSSlider sliderWithValue:0 minValue:-12 maxValue:12 target:target action:@selector(act:)];
    NSSlider *large = [NSSlider sliderWithValue:1000 minValue:0 maxValue:2000 target:target action:@selector(act:)];
    stack(window, @[ small, middle, large ]);
    render_make_key(window);
    NSArray<NSSlider *> *sliders = @[ small, middle, large ];
    double steps[] = { 0.01, 1, 20 };
    for (NSUInteger i = 0; i < sliders.count; i++) {
        [window makeFirstResponder:sliders[i]];
        pump();
        double before = sliders[i].doubleValue;
        press(window, FC_Right, NO);
        ASSERT_DOUBLE_EQ(sliders[i].doubleValue, before + steps[i], steps[i] / 10);
    }
    ASSERT_EQ(target->actions, 3);
    [window close];
}

/* Return: the focused button's own; with the focus on a check box, a radio button or a slider the default button's */
static void test_return_presses_the_focused_button_or_the_default_one(void) {
    if (!keys_reach_controls()) return;
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init], *ok = [[FCTarget alloc] init];
    FCControls c = controls(window, target);
    NSButton *defaultButton = [NSButton buttonWithTitle:@"OK" target:ok action:@selector(act:)];
    defaultButton.keyEquivalent = @"\r";
    defaultButton.frame = NSMakeRect(230, 10, 80, 26);
    [window.contentView addSubview:defaultButton];
    render_make_key(window);
    [window makeFirstResponder:c.button];
    pump();
    press(window, FC_Return, NO);
    ASSERT_EQ(target->actions, 1);
    ASSERT_EQ(ok->actions, 0);
    int expected = 0;
    for (NSView *view in @[ c.check, c.two, c.slider, c.view ]) {
        [window makeFirstResponder:view];
        pump();
        press(window, FC_Return, NO);
        ASSERT_EQ(ok->actions, ++expected);
    }
    ASSERT_EQ(target->actions, 1);
    ASSERT_EQ(c.check.state, NSControlStateValueOff);
    [window close];
}

/* An item of the menu with a bare arrow key does not take it from a control which uses it */
static void test_bare_keys_of_the_menu_leave_the_arrow_keys_to_the_controls(void) {
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init], *item = [[FCTarget alloc] init];
    FCControls c = controls(window, target);
    NSMenu *saved = NSApp.mainMenu, *main = [[NSMenu alloc] initWithTitle:@"main"];
    NSMenuItem *top = [main addItemWithTitle:@"Playback" action:NULL keyEquivalent:@""];
    top.submenu = [[NSMenu alloc] initWithTitle:@"Playback"];
    unichar right = NSRightArrowFunctionKey;
    NSMenuItem *forward = [top.submenu addItemWithTitle:@"Forward"
                                                 action:@selector(act:)
                                          keyEquivalent:[NSString stringWithCharacters:&right length:1]];
    forward.keyEquivalentModifierMask = 0;
    forward.target = item;
    NSApp.mainMenu = main;
    render_make_key(window);
    [window makeFirstResponder:c.view];
    pump();
    press(window, FC_Right, NO);
    int fromView = item->actions;
    [window makeFirstResponder:c.segments];
    pump();
    press(window, FC_Right, NO);
    int fromSegments = item->actions - fromView;
    NSApp.mainMenu = saved;
    ASSERT_EQ(fromView, 1);
    ASSERT_EQ(fromSegments, 0);
    ASSERT_EQ(c.segments.selectedSegment, 2);
    [window close];
}

static void test_the_first_focus_of_a_window_is_no_button(void) {
    FCTarget *target = [[FCTarget alloc] init];
    NSWindow *window = new_window();
    NSButton *button = [NSButton buttonWithTitle:@"Push" target:target action:@selector(act:)];
    NSButton *check = [NSButton checkboxWithTitle:@"Check" target:target action:@selector(act:)];
    stack(window, @[ button, check ]);
    render_make_key(window);
    pump();
    ASSERT_TRUE(window.firstResponder == window);
    press(window, FC_Tab, NO);
    ASSERT_TRUE(window.firstResponder == button);
    [window close];

    window = new_window();
    button = [NSButton buttonWithTitle:@"Push" target:target action:@selector(act:)];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    stack(window, @[ button, field ]);
    render_make_key(window);
    pump();
    ASSERT_TRUE(window.firstResponder == field);
    [window close];
}

/* A control which the program keeps from the first responder is no stop */
static void test_a_control_which_refuses_the_focus_is_no_stop(void) {
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init];
    FCControls c = controls(window, target);
    c.button.refusesFirstResponder = YES;
    c.segments.refusesFirstResponder = YES;
    render_make_key(window);
    pump();
    ASSERT_TRUE(window.firstResponder == c.field);
    press(window, FC_Tab, NO);
    ASSERT_TRUE(window.firstResponder == c.check);
    [window makeFirstResponder:c.popup];
    press(window, FC_Tab, NO);
    ASSERT_TRUE(window.firstResponder == c.slider);
    c.button.refusesFirstResponder = NO;
    [window makeFirstResponder:c.field];
    pump();
    press(window, FC_Tab, NO);
    ASSERT_TRUE(window.firstResponder == c.button);
    [window close];
}

/* --- Toolbars --- */

@interface FCToolbar : NSObject <NSToolbarDelegate> {
@public
    BOOL selects;
    NSSegmentedControl *segments;
}
@end
@implementation FCToolbar
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[ @"a", @"b" ]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[ @"a", @"b" ]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar {
    return selects ? @[ @"a", @"b" ] : @[];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
        itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
    willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = identifier;
    item.target = self;
    item.action = @selector(act:);
    if (!selects && [identifier isEqualToString:@"b"]) {
        /* a control in a view of the program's own */
        segments = [NSSegmentedControl segmentedControlWithLabels:@[ @"<", @">" ]
                                                     trackingMode:NSSegmentSwitchTrackingMomentary
                                                           target:self
                                                           action:@selector(act:)];
        NSView *around = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 80, 26)];
        segments.frame = NSMakeRect(0, 0, 80, 26);
        [around addSubview:segments];
        item.view = around;
    }
    return item;
}
- (void)act:(id)sender { (void)sender; }
@end

static void test_the_buttons_of_a_toolbar_are_no_stops_unless_they_select(void) {
    for (int selects = 0; selects < 2; selects++) {
        NSWindow *window = new_window();
        FCTarget *target = [[FCTarget alloc] init];
        FCToolbar *delegate = [[FCToolbar alloc] init];
        delegate->selects = selects;
        NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:selects ? @"FCSelects" : @"FCPushes"];
        toolbar.delegate = delegate;
        window.toolbar = toolbar;
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
        NSButton *button = [NSButton buttonWithTitle:@"Push" target:target action:@selector(act:)];
        stack(window, @[ field, button ]);
        render_make_key(window);
        pump();
        ASSERT_TRUE(window.firstResponder == field);
        if (delegate->segments) delegate->segments.segmentCount = 3; /* (the peers of the segments are made again) */
        press(window, FC_Tab, NO);
        ASSERT_TRUE(window.firstResponder == button);
        /* (the view which has the focus in a toolbar is not in the content: the window is the first responder) */
        press(window, FC_Tab, NO);
        ASSERT_EQ(window.firstResponder == field, !selects);
        if (selects) {
            press(window, FC_Tab, NO);
            press(window, FC_Tab, NO);
            ASSERT_TRUE(window.firstResponder == field);
        }
        [window close];
    }
}

/* --- Clicks --- */

#ifdef _WIN32
static void click(NSView *view, NSInteger segment) {
    _CRWin32View *peer = _cr_win32_view([view _peer]);
    HWND hwnd = segment >= 0 ? peer->children[(NSUInteger)segment]->hwnd : peer->hwnd;
    LPARAM at = MAKELPARAM(8, 8);
    PostMessageW(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, at);
    PostMessageW(hwnd, WM_LBUTTONUP, 0, at);
    pump();
}

/* (On GTK: test_click_focus.m, with the clicks of the X server) */
static void test_a_click_on_a_control_leaves_the_focus_where_it_is(void) {
    NSWindow *window = new_window();
    FCTarget *target = [[FCTarget alloc] init];
    FCControls c = controls(window, target);
    render_make_key(window);
    pump();
    _CRWin32Window *w = _cr_win32_window_peer(window);
    for (NSView *focused in @[ c.field, c.view ]) {
        [window makeFirstResponder:focused];
        pump();
        HWND before = GetFocus();
        struct {
            __unsafe_unretained NSView *view;
            NSInteger segment;
        } clicked[] = { { c.button, -1 }, { c.check, -1 }, { c.one, -1 }, { c.segments, 0 }, { c.two, -1 }, { c.segments, 1 } };
        for (size_t i = 0; i < sizeof(clicked) / sizeof(clicked[0]); i++) {
            target->actions = 0;
            click(clicked[i].view, clicked[i].segment);
            ASSERT_EQ(target->actions, 1);
            ASSERT_TRUE(target->sender == clicked[i].view);
            ASSERT_TRUE(window.firstResponder == focused);
            if (w->active) ASSERT_TRUE(GetFocus() == before);
        }
        click(c.slider, -1);
        ASSERT_TRUE(window.firstResponder == focused);
        if (w->active) ASSERT_TRUE(GetFocus() == before);

        /* the list of a pop-up needs the focus of the system while it is open, the first responder stays */
        HWND combo = _cr_win32_view([c.popup _peer])->hwnd;
        PostMessageW(combo, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(8, 8));
        PostMessageW(combo, WM_LBUTTONUP, 0, MAKELPARAM(8, 8));
        pump();
        ASSERT_TRUE(SendMessageW(combo, CB_GETDROPPEDSTATE, 0, 0));
        ASSERT_TRUE(window.firstResponder == focused);
        PostMessageW(combo, WM_KEYDOWN, VK_ESCAPE, 1);
        pump();
        ASSERT_TRUE(!SendMessageW(combo, CB_GETDROPPEDSTATE, 0, 0));
        ASSERT_TRUE(window.firstResponder == focused);
        if (w->active) ASSERT_TRUE(GetFocus() == before);
    }
    [window close];
}

static void test_a_click_does_not_focus_a_view_which_refuses_it(void) {
    NSWindow *window = new_window();
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    FCKeyboardOnlyView *view = [[FCKeyboardOnlyView alloc] initWithFrame:NSZeroRect];
    stack(window, @[ field, view ]);
    render_make_key(window);
    [window makeFirstResponder:field];
    pump();
    click(view, -1);
    ASSERT_TRUE(window.firstResponder == field);
    press(window, FC_Tab, NO);
    ASSERT_TRUE(window.firstResponder == view);
    [window close];
}
#endif

void run_focus_chain_tests(void) {
    RUN_TEST(test_tab_reaches_every_enabled_control);
    RUN_TEST(test_tab_goes_through_a_row_from_left_to_right);
    RUN_TEST(test_the_control_with_the_focus_is_marked);
#if !defined(_WIN32) && CR_GTK == 3
    RUN_TEST(test_a_slider_whose_knob_has_no_border_is_marked);
#endif
    RUN_TEST(test_tab_reaches_groups_without_a_choice);
#if defined(_WIN32) || CR_GTK == 3
    RUN_TEST(test_a_list_without_a_selection_is_marked);
#endif
    RUN_TEST(test_space_presses_what_has_the_focus);
    RUN_TEST(test_arrow_keys_change_what_has_the_focus);
    RUN_TEST(test_arrow_keys_do_not_press_momentary_segments);
    RUN_TEST(test_arrow_keys_move_a_slider_in_its_range);
    RUN_TEST(test_return_presses_the_focused_button_or_the_default_one);
    RUN_TEST(test_bare_keys_of_the_menu_leave_the_arrow_keys_to_the_controls);
    RUN_TEST(test_the_first_focus_of_a_window_is_no_button);
    RUN_TEST(test_a_control_which_refuses_the_focus_is_no_stop);
    RUN_TEST(test_the_buttons_of_a_toolbar_are_no_stops_unless_they_select);
#ifdef _WIN32
    RUN_TEST(test_a_click_on_a_control_leaves_the_focus_where_it_is);
    RUN_TEST(test_a_click_does_not_focus_a_view_which_refuses_it);
#endif
}
