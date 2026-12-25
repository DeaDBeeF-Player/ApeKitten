/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The proportions of the items of a preferences toolbar (items with a picture above a label, as a program's
 * Preferences window has them), equal to what AppKit gives at every scale. Measured on macOS with NSToolbar,
 * NSWindowToolbarStylePreference, display mode icon and label, regular size, items whose image is a 32 x 32 pt
 * canvas with a 22 pt glyph in the middle:
 *
 *   item (NSToolbarPlatterView):   48 pt high; 55 pt wide at least, else its label's width + 12
 *   items:                         1 pt apart
 *   picture (NSToolbarButton):     32 x 32 pt, flush with the top of the item (the glyph: 5 pt below the top, 22 pt)
 *   label (_NSToolbarItemViewerLabelView): the system font at 11 pt, a line 14 pt high, its bottom 5 pt above the
 *                                  bottom of the item (it overlaps the canvas' padding by 3 pt)
 *   the selected item:             a grey rounded background filling the item (48 pt high)
 *
 * So icon canvas : label font : item height = 32 : 11 : 48; the glyph : label font is 2 : 1. (Real Windows 11 at 200 %
 * before the fix, the user's picture: glyph about 12 pt next to a 13 pt label, 20 pt canvas: 20 : 13.)
 * On Windows the picture is also checked at scale 1 and 2 (the glyph is 22 points: 22 and 44 pixels).
 * GTK 3, GTK 4 and Windows. Suite "toolbarmetrics" (--suite=toolbarmetrics).
 */
#import <Cocoa/Cocoa.h>
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "../ApeKitten/AppKit/_CRViewLayout.h"
#import "../ApeKitten/AppKit/backend/_crb_theme.h"
#import "win32/test_png.h"
#else
#import "gtk_test_helpers.h"
#import "render_view.h"
#import "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#include <pango/pangocairo.h>
#endif
#import "test_harness.h"

#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
static void pump(void) { _CRPlatformPumpMainLoop(30); }
#else
static void pump(void) {
    for (int i = 0; i < 60; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}
#endif

@interface TMDelegate : NSObject <NSToolbarDelegate>
@end

static NSArray<NSString *> *labels(void) {
    return @[ @"Sound", @"Playback", @"View", @"General", @"Image Library", @"Network", @"Shortcuts", @"Plugins" ];
}

@implementation TMDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return labels();
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return labels();
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar {
    return labels();
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = identifier;
    /* the program's way: a 32 pt canvas, the glyph 22 pt in the middle */
    NSImage *image = [NSImage imageWithSize:NSMakeSize(32, 32) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        [[NSColor blackColor] setFill];
        [NSBezierPath fillRect:NSMakeRect(5, 5, 22, 22)];
        return YES;
    }];
    image.template = YES;
    item.image = image;
    item.target = self;
    item.action = @selector(go:);
    return item;
}
- (void)go:(id)sender {
}
@end

static TMDelegate *g_delegate;
static NSToolbar *g_toolbar;

static NSWindow *open_window(void) {
    [NSApplication sharedApplication];
    g_delegate = [[TMDelegate alloc] init];
    g_toolbar = [[NSToolbar alloc] initWithIdentifier:@"ToolbarMetricsTest"];
    g_toolbar.delegate = g_delegate;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 120)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    window.toolbar = g_toolbar;
    g_toolbar.selectedItemIdentifier = @"Sound";
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

/* A window does not get narrower than its toolbar, and frameRectForContentRect: tells so before it is resized */
static void test_frame_for_a_content_narrower_than_the_toolbar(void) {
    NSWindow *window = open_window();
    NSRect wide = [window frameRectForContentRect:NSMakeRect(0, 0, 900, 200)];
    ASSERT_DOUBLE_EQ(wide.size.width, 900, 0.5);
    NSRect frame = [window frameRectForContentRect:NSMakeRect(0, 0, 100, 200)];
    ASSERT_TRUE(frame.size.width >= 8 * 55);
    [window setFrame:NSMakeRect(0, 0, 100, frame.size.height) display:YES];
    pump();
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.width, frame.size.width, 1.0);
    [window close];
}

/* The toolbar's buttons and the other segmented controls, the search field and the pop-up button of a
   sidebar (21 pt in a 20 pt container), in one window; the picture test of both backends shows it */
static NSImage *glyph_image(int kind) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        [[NSColor blackColor] setFill];
        if (kind == 0) [NSBezierPath fillRect:NSMakeRect(2, 2, 12, 12)];
        else [NSBezierPath fillRect:NSMakeRect(3, 3, 4 + 2 * (kind % 4), 10)];
        return YES;
    }];
    image.template = YES;
    return image;
}

static NSWindow *open_rounded_window(void) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 440, 150)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSView *content = window.contentView;
    /* a row of buttons as the main window's toolbar has: the sidebar button, the transport buttons */
    NSSegmentedControl *one = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(10, 110, 24, 24)];
    one.segmentStyle = NSSegmentStyleRounded;
    one.trackingMode = NSSegmentSwitchTrackingMomentary;
    one.segmentCount = 1;
    [one setImage:glyph_image(0) forSegment:0];
    [one setWidth:24 forSegment:0];
    [content addSubview:one];
    NSSegmentedControl *bar = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(44, 110, 130, 24)];
    bar.segmentStyle = NSSegmentStyleRounded;
    bar.trackingMode = NSSegmentSwitchTrackingMomentary;
    bar.segmentCount = 5;
    for (NSInteger i = 0; i < 5; i++) {
        [bar setImage:glyph_image((int)i + 1) forSegment:i];
        [bar setWidth:24 forSegment:i];
    }
    [content addSubview:bar];
    NSSegmentedControl *square = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(190, 110, 60, 22)];
    square.segmentStyle = NSSegmentStyleSmallSquare;
    square.trackingMode = NSSegmentSwitchTrackingMomentary;
    square.segmentCount = 2;
    [square setLabel:@"+" forSegment:0];
    [square setLabel:@"-" forSegment:1];
    [square setWidth:30 forSegment:0];
    [square setWidth:30 forSegment:1];
    [content addSubview:square];
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
    button.frame = NSMakeRect(270, 108, 90, 28);
    [content addSubview:button];
    /* search fields: empty and with text */
    NSSearchField *empty = [[NSSearchField alloc] initWithFrame:NSMakeRect(10, 70, 200, 24)];
    [content addSubview:empty];
    NSSearchField *filled = [[NSSearchField alloc] initWithFrame:NSMakeRect(230, 70, 200, 24)];
    filled.stringValue = @"night";
    [content addSubview:filled];
    /* the pop-up of the sidebar: 21 pt high in a container of 20 */
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(10, 30, 200, 20)];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 200, 21) pullsDown:NO];
    [popup addItemsWithTitles:@[ @"Albums", @"Artists", @"Genres" ]];
    [container addSubview:popup];
    [content addSubview:container];
    NSPopUpButton *plain = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(230, 28, 200, 24) pullsDown:NO];
    [plain addItemsWithTitles:@[ @"Albums", @"Artists", @"Genres" ]];
    [content addSubview:plain];
    [window makeKeyAndOrderFront:nil];
    return window;
}

/* A custom view in a toolbar item (a slider of the program's own: a control made 163 x 26 with no intrinsic size,
   holding a 120 x 26 overlay centred by constraints). AppKit makes the item as high as the view; the toolbar used the toolkit's
   preferred height of the view (13 pt) and cut the overlay off at the top and bottom, on Windows and Linux. */
@interface SliderLikeOverlay : NSView
@end
@implementation SliderLikeOverlay
- (NSSize)intrinsicContentSize {
    return NSMakeSize(120, 26);
}
@end

@interface SliderLikeBar : NSControl
@property(nonatomic) SliderLikeOverlay *overlay;
@end
@implementation SliderLikeBar
@end

@interface SliderLikeDelegate : NSObject <NSToolbarDelegate>
@property(nonatomic) SliderLikeBar *bar;
@end
@implementation SliderLikeDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return @[ @"slider" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return @[ @"slider" ];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    _bar = [[SliderLikeBar alloc] initWithFrame:NSMakeRect(0, 0, 163, 26)];
    _bar.translatesAutoresizingMaskIntoConstraints = NO;
    _bar.wantsLayer = YES;
    _bar.overlay = [[SliderLikeOverlay alloc] initWithFrame:NSZeroRect];
    [_bar addSubview:_bar.overlay];
    _bar.overlay.translatesAutoresizingMaskIntoConstraints = NO;
    [_bar.overlay.centerXAnchor constraintEqualToAnchor:_bar.centerXAnchor].active = YES;
    [_bar.overlay.centerYAnchor constraintEqualToAnchor:_bar.centerYAnchor].active = YES;
    item.view = _bar;
    return item;
}
@end

static SliderLikeDelegate *g_slider_delegate;

static void test_a_toolbar_item_view_keeps_the_height_of_its_frame(void) {
    [NSApplication sharedApplication];
    g_slider_delegate = [[SliderLikeDelegate alloc] init];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"SliderLikeToolbar"];
    toolbar.delegate = g_slider_delegate;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 120)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    window.toolbar = toolbar;
    [window makeKeyAndOrderFront:nil];
    pump();
    SliderLikeBar *bar = g_slider_delegate.bar;
    ASSERT_TRUE(bar != nil);
    ASSERT_TRUE(bar.frame.size.height >= 26 - 0.5);
    /* the overlay is inside the bar, whole */
    NSRect overlay = g_slider_delegate.bar.overlay.frame;
    ASSERT_DOUBLE_EQ(overlay.size.height, 26, 0.5);
    ASSERT_DOUBLE_EQ(overlay.size.width, 120, 0.5);
    ASSERT_TRUE(overlay.origin.y >= -0.5);
    ASSERT_TRUE(overlay.origin.y + overlay.size.height <= bar.frame.size.height + 0.5);
    [window close];
}

#ifdef _WIN32

static _CRWin32Control *item_at(NSWindow *window, NSUInteger i) {
    _CRWin32Window *w = _cr_win32_window_peer(window);
    return (_CRWin32Control *)w->toolbar->children[i];
}

/* the face of an item at a scale: the box of the pixels which are not the background, between rows `from` and `to`
   (points), as {left, top, right, bottom} in points, or all -1 */
static void ink_box(_CRWin32Control *button, double scale, int from, int to, double *box) {
    int w = button->width, h = button->height;
    CGContextRef c = CGBitmapContextCreateARGB32((size_t)(w * scale), (size_t)(h * scale));
    CRThemeRGB background = _crb_theme()->windowBackground;
    CGContextSetRGBFillColor(c, background.r, background.g, background.b, 1.0);
    CGContextFillRect(c, CGRectMake(0, 0, w * scale, h * scale));
    CGContextScaleCTM(c, scale, scale);
    [button paintFace:c width:w height:h state:ODS_NOFOCUSRECT];
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    uint32_t back = image_px(image, 0, 0);
    int x0 = 1 << 20, y0 = 1 << 20, x1 = -1, y1 = -1;
    for (int y = (int)(from * scale); y < (int)(to * scale); y++) {
        for (int x = 0; x < (int)(w * scale); x++) {
            if (image_px(image, x, y) != back) {
                if (x < x0) x0 = x;
                if (x > x1) x1 = x;
                if (y < y0) y0 = y;
                if (y > y1) y1 = y;
            }
        }
    }
    CGImageRelease(image);
    if (x1 < 0) {
        box[0] = box[1] = box[2] = box[3] = -1;
        return;
    }
    box[0] = x0 / scale;
    box[1] = y0 / scale;
    box[2] = (x1 + 1) / scale;
    box[3] = (y1 + 1) / scale;
}

static void test_items_are_48_high_and_55_wide_at_least_with_the_label_in_11_points(void) {
    NSWindow *window = open_window();
    for (NSUInteger i = 0; i < labels().count; i++) {
        _CRWin32Control *item = item_at(window, i);
        ASSERT_EQ(item->height, 48);
        ASSERT_TRUE(item->width >= 55);
        ASSERT_DOUBLE_EQ(item->fontSize, 11.0, 0.01);
    }
    /* the short labels take the minimum, a long one its label's width + 12 */
    ASSERT_EQ(item_at(window, 0)->width, 55);
    ASSERT_EQ(item_at(window, 2)->width, 55);
    ASSERT_TRUE(item_at(window, 4)->width > 75); /* "Image Library" (about 72 pt at 11 pt, + 12) */
    ASSERT_TRUE(item_at(window, 4)->width < 100);
    [window close];
}

/* The items are centred in the window's current width, as AppKit has them, also after the window gets wider
   (a Preferences pane which is wider than the one before) or narrower */
static void assert_items_centred(NSWindow *window) {
    _CRWin32Control *first = item_at(window, 0), *last = item_at(window, 7);
    int left = first->x;
    int right = (int)window.contentView.frame.size.width - (last->x + last->width);
    ASSERT_TRUE(left > 6);
    ASSERT_TRUE(left - right >= -2 && left - right <= 2);
}

static void test_toolbar_items_are_centred_in_the_window(void) {
    NSWindow *window = open_window();
    assert_items_centred(window);
    NSRect frame = window.frame;
    int x0 = item_at(window, 7)->x;
    [window setFrame:NSMakeRect(0, 0, frame.size.width + 400, frame.size.height) display:YES];
    pump();
    assert_items_centred(window);
    ASSERT_EQ(item_at(window, 7)->x, x0 + 200);
    [window setFrame:NSMakeRect(0, 0, frame.size.width - 100, frame.size.height) display:YES];
    pump();
    assert_items_centred(window);
    [window close];
}

static void test_items_are_one_point_apart(void) {
    NSWindow *window = open_window();
    for (NSUInteger i = 0; i + 1 < labels().count; i++) {
        _CRWin32Control *a = item_at(window, i), *b = item_at(window, i + 1);
        ASSERT_EQ(b->x - (a->x + a->width), 1);
    }
    [window close];
}

static void test_the_glyph_is_22_points_above_the_label_at_every_scale(void) {
    NSWindow *window = open_window();
    _CRWin32Control *item = item_at(window, 1);
    for (int scale = 1; scale <= 2; scale++) {
        double box[4];
        /* the canvas rows (the label's line starts 3 pt above its bottom edge): the glyph alone is there */
        ink_box(item, scale, 0, 28, box);
        ASSERT_DOUBLE_EQ(box[3] - box[1], 22.0, 1.0 / scale);
        ASSERT_DOUBLE_EQ(box[2] - box[0], 22.0, 1.0 / scale);
        ASSERT_DOUBLE_EQ(box[1], 5.0, 1.0 / scale);                       /* the canvas is flush with the top */
        ASSERT_DOUBLE_EQ((box[0] + box[2]) / 2, item->width / 2.0, 1.0);  /* and centred */
        /* the label is under the glyph: ink between its bottom and the bottom of the item, nothing past the 5 pt
           below the line */
        double label[4];
        ink_box(item, scale, 28, item->height, label);
        ASSERT_TRUE(label[1] >= 0);
        ASSERT_TRUE(label[1] > box[3]);
        ASSERT_TRUE(label[3] <= item->height - 5 + 1);
        /* the label's text is about as high as 11 pt text: 7 to 12 pt (an ascender to a descender) */
        ASSERT_TRUE(label[3] - label[1] >= 7 && label[3] - label[1] <= 14);
    }
    [window close];
}

/* A Preferences window swaps its content view for each tab; the toolbar (its items and their native windows)
   must not be made again each time, which made the whole window flash */
static void test_swapping_the_content_view_keeps_the_toolbar_items(void) {
    NSWindow *window = open_window();
    _CRWin32Window *w = _cr_win32_window_peer(window);
    _CRWin32View *bar = w->toolbar;
    _CRWin32Control *first = item_at(window, 0), *last = item_at(window, 7);
    HWND firstHwnd = first->hwnd, lastHwnd = last->hwnd;
    ASSERT_TRUE(firstHwnd != NULL && IsWindow(firstHwnd));
    for (int i = 0; i < 4; i++) {
        window.contentView = nil;
        NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300 + 20 * i, 100 + 10 * i)];
        window.contentView = view;
        pump();
        ASSERT_TRUE(w->toolbar == bar);
        ASSERT_TRUE(item_at(window, 0) == first && item_at(window, 7) == last);
        ASSERT_TRUE(first->hwnd == firstHwnd && last->hwnd == lastHwnd);
        ASSERT_TRUE(IsWindow(firstHwnd) && IsWindow(lastHwnd));
    }
    ASSERT_TRUE([g_toolbar.selectedItemIdentifier isEqualToString:@"Sound"]);
    [window close];
}

static void write_picture_of_window(NSWindow *window, NSString *path);

/* CR_TEST_SHOTS (a folder): roundedcontrols-<dpi>.png, a picture of the rounded controls, is written there */
static void test_picture_of_the_rounded_controls(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    NSWindow *window = open_rounded_window();
    pump();
    NSString *path = [NSString stringWithFormat:@"%s/roundedcontrols-%d.png", folder, (int)(window.backingScaleFactor * 96 + 0.5)];
    write_picture_of_window(window, path);
    [window close];
}

/* CR_TEST_SHOTS (a folder): toolbarmetrics-<dpi>.png, a picture of the window with the toolbar, is written there */
static void test_picture_of_the_toolbar(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    NSWindow *window = open_window();
    NSString *path = [NSString stringWithFormat:@"%s/toolbarmetrics-%d.png", folder, (int)(window.backingScaleFactor * 96 + 0.5)];
    write_picture_of_window(window, path);
    [window close];
}

/* What is on the screen of the window, the native controls included, as a PNG */
static void write_picture_of_window(NSWindow *window, NSString *path) {
    _CRWin32Window *w = _cr_win32_window_peer(window);
    SendMessageW(w->hwnd, WM_ACTIVATE, WA_ACTIVE, 0);
    _CRPlatformPumpMainLoop(500);
    /* what is on the screen, the native buttons of the toolbar included */
    HWND hwnd = w->hwnd;
    RECT client, outer;
    POINT origin = { 0, 0 };
    GetClientRect(hwnd, &client);
    GetWindowRect(hwnd, &outer);
    ClientToScreen(hwnd, &origin);
    CGContextRef context = CGBitmapContextCreateARGB32((size_t)client.right, (size_t)client.bottom);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    HDC memory = CreateCompatibleDC(NULL);
    HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(image));
    HDC dc = GetWindowDC(hwnd);
    BitBlt(memory, 0, 0, client.right, client.bottom, dc, origin.x - outer.left, origin.y - outer.top, SRCCOPY);
    ReleaseDC(hwnd, dc);
    GdiFlush();
    SelectObject(memory, old);
    DeleteDC(memory);
    size_t stride;
    unsigned char *pixels = _cr_image_pixels(image, &stride); /* (GDI leaves the alpha at 0) */
    for (int y = 0; y < client.bottom; y++) {
        for (int x = 0; x < client.right; x++) pixels[(size_t)y * stride + (size_t)x * 4 + 3] = 255;
    }
    NSData *png = png_data(image);
    [png writeToFile:path atomically:YES];
}

void run_toolbarmetrics_tests(void) {
    RUN_TEST(test_picture_of_the_toolbar);
    RUN_TEST(test_picture_of_the_rounded_controls);
    RUN_TEST(test_swapping_the_content_view_keeps_the_toolbar_items);
    RUN_TEST(test_frame_for_a_content_narrower_than_the_toolbar);
    RUN_TEST(test_items_are_48_high_and_55_wide_at_least_with_the_label_in_11_points);
    RUN_TEST(test_items_are_one_point_apart);
    RUN_TEST(test_toolbar_items_are_centred_in_the_window);
    RUN_TEST(test_the_glyph_is_22_points_above_the_label_at_every_scale);
    RUN_TEST(test_a_toolbar_item_view_keeps_the_height_of_its_frame);
}

#else /* GTK */

static void collect(GtkWidget *w, GtkWidget **out, int *n) {
    if (_cr_gtk_has_class(w, "cr-toolbar-item") && *n < 8) out[(*n)++] = w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) collect(c, out, n);
}

static int items_of(NSWindow *window, GtkWidget **out) {
    int n = 0;
    collect([window _gtkWindowWidget], out, &n);
    return n;
}

/* the distance from the left edge of item i to that of the next */
static int pitch(NSWindow *window, GtkWidget **items, int i) {
    double ax = 0, ay = 0, bx = 0, by = 0;
    GtkWidget *top = [window _gtkWindowWidget];
    _cr_gtk_translate_point(items[i], top, 0, 0, &ax, &ay);
    _cr_gtk_translate_point(items[i + 1], top, 0, 0, &bx, &by);
    return (int)(bx - ax + 0.5);
}

static void test_items_are_48_high_and_55_wide_at_least(void) {
    NSWindow *window = open_window();
    GtkWidget *items[8];
    ASSERT_EQ(items_of(window, items), 8);
    /* the width of an item is its pitch less the 1 pt gap (GTK 4's widget width leaves its padding out) */
    for (int i = 0; i < 8; i++) {
        ASSERT_EQ(_cr_gtk_height(items[i]), 48);
        if (i + 1 < 8) ASSERT_TRUE(pitch(window, items, i) - 1 >= 55);
    }
    ASSERT_EQ(pitch(window, items, 0) - 1, 55);
    ASSERT_EQ(pitch(window, items, 2) - 1, 55);
    ASSERT_TRUE(pitch(window, items, 4) - 1 > 60); /* "Image Library": its label's width + 12 */
    [window close];
}

static void test_the_picture_is_the_32_point_canvas_above_the_label_in_11_points(void) {
    NSWindow *window = open_window();
    GtkWidget *items[8];
    ASSERT_EQ(items_of(window, items), 8);
    GtkWidget *box = _cr_gtk_get_child(items[1]);
    GtkWidget *icon = _cr_gtk_first_child(box);
    GtkWidget *label = icon ? _cr_gtk_next_sibling(icon) : NULL;
    ASSERT_TRUE(icon != NULL && label != NULL);
    ASSERT_TRUE(GTK_IS_LABEL(label));
    ASSERT_EQ(_cr_gtk_width(icon), 32);
    ASSERT_EQ(_cr_gtk_height(icon), 32);
    /* the picture first, the label under it */
    ASSERT_TRUE(gtk_orientable_get_orientation(GTK_ORIENTABLE(box)) == GTK_ORIENTATION_VERTICAL);
    /* 11 px of CSS: 11 points of AppKit */
    PangoContext *context = gtk_widget_get_pango_context(label);
    const PangoFontDescription *font = pango_context_get_font_description(context);
    double size = pango_font_description_get_size(font) / (double)PANGO_SCALE;
    if (!pango_font_description_get_size_is_absolute(font)) size *= pango_cairo_context_get_resolution(context) / 72.0;
    ASSERT_DOUBLE_EQ(size, 11.0, 0.6);
    [window close];
}

static void test_items_are_one_point_apart(void) {
    NSWindow *window = open_window();
    GtkWidget *items[8];
    ASSERT_EQ(items_of(window, items), 8);
    for (int i = 0; i + 1 < 8; i++) {
        double ax = 0, ay = 0, bx = 0, by = 0;
        GtkWidget *top = [window _gtkWindowWidget];
        ASSERT_TRUE(_cr_gtk_translate_point(items[i], top, 0, 0, &ax, &ay));
        ASSERT_TRUE(_cr_gtk_translate_point(items[i + 1], top, 0, 0, &bx, &by));
#if CR_GTK == 3 /* (GTK 4's widget width leaves the padding out: the pitch is tested above) */
        ASSERT_DOUBLE_EQ(bx - (ax + _cr_gtk_width(items[i])), 1.0, 1.0);
#endif
        ASSERT_DOUBLE_EQ(ay, by, 0.5);
    }
    [window close];
}

/* The items are centred in the window's current width, as AppKit has them, also after the window gets wider
   (a Preferences pane which is wider than the one before) or narrower */
static void assert_items_centred(NSWindow *window, double *lastX) {
    GtkWidget *items[8];
    ASSERT_EQ(items_of(window, items), 8);
    GtkWidget *top = [window _gtkWindowWidget];
    double x0 = 0, y0 = 0, x7 = 0, y7 = 0;
    ASSERT_TRUE(_cr_gtk_translate_point(items[0], top, 0, 0, &x0, &y0));
    ASSERT_TRUE(_cr_gtk_translate_point(items[7], top, 0, 0, &x7, &y7));
    double right = _cr_gtk_width(top) - (x7 + _cr_gtk_width(items[7]));
    ASSERT_TRUE(x0 > 6);
    ASSERT_DOUBLE_EQ(x0, right, 2.0);
    if (lastX) *lastX = x7;
}

static void test_toolbar_items_are_centred_in_the_window(void) {
    NSWindow *window = open_window();
    double x7 = 0, x7wide = 0;
    assert_items_centred(window, &x7);
    NSRect frame = window.frame;
    [window setFrame:NSMakeRect(0, 0, frame.size.width + 400, frame.size.height) display:YES];
    pump();
    assert_items_centred(window, &x7wide);
    /* the items moved by half of what the window grew by (the toolkit's own width, which may leave out a frame) */
    ASSERT_TRUE(x7wide > x7 + 150);
    [window setFrame:NSMakeRect(0, 0, frame.size.width - 100, frame.size.height) display:YES];
    pump();
    assert_items_centred(window, NULL);
    [window close];
}

/* Swapping the content view keeps the toolbar's items (the same widgets), the selection included */
static void test_swapping_the_content_view_keeps_the_toolbar_items(void) {
    NSWindow *window = open_window();
    GtkWidget *items[8];
    ASSERT_EQ(items_of(window, items), 8);
    for (int i = 0; i < 4; i++) {
        window.contentView = nil;
        window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300 + 20 * i, 100 + 10 * i)];
        pump();
        GtkWidget *again[8];
        ASSERT_EQ(items_of(window, again), 8);
        for (int k = 0; k < 8; k++) ASSERT_TRUE(again[k] == items[k]);
        ASSERT_TRUE(gtk_widget_get_parent(items[0]) != NULL);
    }
    ASSERT_TRUE(_cr_gtk_has_class(items[0], "cr-selected"));
    [window close];
}

/* CR_TEST_SHOTS (a folder): toolbarmetrics-gtk<3|4>.png, a picture of the toolbar, is written there */
static void test_picture_of_the_toolbar(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    NSWindow *window = open_window();
    GtkWidget *items[8];
    ASSERT_EQ(items_of(window, items), 8);
    CRRender r = render_gtk_widget(gtk_widget_get_parent(items[0]));
    ASSERT_TRUE(r.pixels != NULL);
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)r.pixels, CAIRO_FORMAT_RGB24, r.width, r.height, r.width * 4);
    cairo_surface_write_to_png(s, [[NSString stringWithFormat:@"%s/toolbarmetrics-gtk%d.png", folder, CR_GTK] UTF8String]);
    cairo_surface_destroy(s);
    render_free(r);
    [window close];
}

/* CR_TEST_SHOTS (a folder): roundedcontrols-gtk<3|4>.png, a picture of the rounded controls, is written there */
static void test_picture_of_the_rounded_controls(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    NSWindow *window = open_rounded_window();
    pump();
    CRRender r = render_view(window.contentView);
    ASSERT_TRUE(r.pixels != NULL);
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)r.pixels, CAIRO_FORMAT_RGB24, r.width, r.height, r.width * 4);
    cairo_surface_write_to_png(s, [[NSString stringWithFormat:@"%s/roundedcontrols-gtk%d.png", folder, CR_GTK] UTF8String]);
    cairo_surface_destroy(s);
    render_free(r);
    [window close];
}

void run_toolbarmetrics_tests(void) {
    RUN_TEST(test_picture_of_the_toolbar);
    RUN_TEST(test_picture_of_the_rounded_controls);
    RUN_TEST(test_swapping_the_content_view_keeps_the_toolbar_items);
    RUN_TEST(test_frame_for_a_content_narrower_than_the_toolbar);
    RUN_TEST(test_items_are_48_high_and_55_wide_at_least);
    RUN_TEST(test_the_picture_is_the_32_point_canvas_above_the_label_in_11_points);
    RUN_TEST(test_items_are_one_point_apart);
    RUN_TEST(test_toolbar_items_are_centred_in_the_window);
    RUN_TEST(test_a_toolbar_item_view_keeps_the_height_of_its_frame);
}

#endif
