/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The selected item of a toolbar of selectable items (a preferences window's panes), as AppKit draws it: a rounded
 * background in the text colour at a low opacity (9 % light, 11 % dark; 7 % under the pointer and 14 % pressed for
 * the others), the template picture and the label in the accent colour; in a window which is not active no accent,
 * the labels and template pictures at half strength; pictures which are not templates keep their colours.
 * Rendered through the widget snapshot (tests/render_view.h). The Windows counterpart is test_toolbar_selection in
 * test_win32_controls.m.
 * Suite "toolbarselect" (--suite=toolbarselect).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "render_view.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

@interface TSDelegate : NSObject <NSToolbarDelegate>
@property (nonatomic) int actions;
@end

@implementation TSDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return @[ @"first", @"second", @"colored" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = @"MMMM";
    BOOL colored = [identifier isEqualToString:@"colored"];
    NSImage *image = [NSImage imageWithSize:NSMakeSize(20, 20) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [(colored ? [NSColor redColor] : [NSColor blackColor]) setFill];
        [NSBezierPath fillRect:rect];
        return YES;
    }];
    image.template = !colored;
    item.image = image;
    item.target = self;
    item.action = @selector(go:);
    return item;
}
- (void)go:(id)sender {
    self.actions++;
}
@end

/* the n-th button of the toolbar, in order */
static void collect(GtkWidget *w, GtkWidget **out, int *n) {
    if (_cr_gtk_has_class(w, "cr-toolbar-item") && *n < 8) out[(*n)++] = w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) collect(c, out, n);
}

typedef struct {
    __unsafe_unretained NSWindow *window;
    GtkWidget *top;
    GtkWidget *item[3];
} TSFixture;

static TSDelegate *g_delegate;
static NSToolbar *g_toolbar;

static TSFixture fixture(NSString *selected) {
    [NSApplication sharedApplication];
    g_delegate = [[TSDelegate alloc] init];
    g_toolbar = [[NSToolbar alloc] initWithIdentifier:@"ToolbarSelectTest"];
    g_toolbar.delegate = g_delegate;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 120)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.toolbar = g_toolbar;
    g_toolbar.selectedItemIdentifier = selected;
    [window makeKeyAndOrderFront:nil];
    pump(60);
    TSFixture f = { window, [window _gtkWindowWidget], { NULL, NULL, NULL } };
    GtkWidget *all[8];
    int n = 0;
    collect(f.top, all, &n);
    for (int i = 0; i < 3 && i < n; i++) f.item[i] = all[i];
    return f;
}

/* the window as the user sees it when it is the active one (a test display has no window manager to activate it) */
static void set_active(TSFixture f, BOOL active) {
    if (active) gtk_widget_unset_state_flags(f.top, GTK_STATE_FLAG_BACKDROP);
    else gtk_widget_set_state_flags(f.top, GTK_STATE_FLAG_BACKDROP, FALSE);
    pump(10);
}

static unsigned rgb_of(NSColor *colour) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [[colour colorUsingColorSpace:[NSColorSpace sRGBColorSpace]] getRed:&r green:&g blue:&b alpha:&a];
    return (unsigned)(r * 255 + 0.5) << 16 | (unsigned)(g * 255 + 0.5) << 8 | (unsigned)(b * 255 + 0.5);
}

/* `colour` over white at `alpha` */
static unsigned over_white(unsigned colour, double alpha) {
    unsigned out = 0;
    for (int shift = 16; shift >= 0; shift -= 8) {
        double c = (colour >> shift) & 255;
        out |= (unsigned)(255 - (255 - c) * alpha + 0.5) << shift;
    }
    return out;
}

/* `a` moved towards `b` by `t` */
static unsigned mix(unsigned a, unsigned b, double t) {
    unsigned out = 0;
    for (int shift = 16; shift >= 0; shift -= 8) {
        double x = (a >> shift) & 255, y = (b >> shift) & 255;
        out |= (unsigned)(x + (y - x) * t + 0.5) << shift;
    }
    return out;
}

static BOOL near_colour(unsigned a, unsigned b, int tolerance) {
    BOOL near = render_colour_distance(a, b) <= tolerance;
    if (!near) fprintf(stderr, "  (got %06x, wanted %06x within %d)\n", a, b, tolerance);
    return near;
}

/* pixels near a colour (the label is smoothed: not exact) */
static int count_near(CRRender r, unsigned colour, int tolerance, int fromRow) {
    int n = 0;
    for (int y = fromRow; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            if (render_colour_distance(render_pixel(r, x, y), colour) <= tolerance) n++;
        }
    }
    return n;
}

static BOOL is_dark(TSFixture f) { return _cr_gtk_has_class(f.top, "cr-dark"); }

/* the middle of the picture of an item, in its own pixels */
static void picture_middle(GtkWidget *item, int *x, int *y) {
    GtkWidget *box = _cr_gtk_get_child(item);
    GtkWidget *icon = box ? _cr_gtk_first_child(box) : NULL;
    double ix = 0, iy = 0, iw = 0, ih = 0, bx = 0, by = 0, bw = 0, bh = 0;
    int w = 0, h = 0;
    *x = *y = 0;
    /* (GTK 4 gives the origin of a child of a button without the button's padding: the picture is placed in its box,
       and the box in the middle of the button) */
    if (icon && _cr_gtk_test_bounds(icon, box, &ix, &iy, &iw, &ih) && _cr_gtk_test_bounds(box, box, &bx, &by, &bw, &bh)) {
        _cr_gtk_test_size(item, &w, &h);
        *x = (int)((w - bw) / 2 + ix + iw / 2);
        *y = (int)(iy + ih / 2); /* (the box is at the top of the item: the picture is flush with it) */
    }
    if (getenv("APEKITTEN_TOOLBAR_DEBUG")) {
        fprintf(stderr, "  (item %dx%d, box %gx%g, picture %g,%g %gx%g -> %d,%d)\n", w, h, bw, bh, ix, iy, iw, ih, *x, *y);
    }
}

static void maybe_dump(TSFixture f, const char *name) {
    const char *dir = getenv("APEKITTEN_TOOLBAR_DUMP");
    if (!dir) return;
    GtkWidget *bar = gtk_widget_get_parent(f.item[0]);
    CRRender r = render_gtk_widget(bar);
    if (!r.pixels) return;
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, r.width, r.height);
    unsigned *data = (unsigned *)cairo_image_surface_get_data(s);
    int stride = cairo_image_surface_get_stride(s) / 4;
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) data[y * stride + x] = r.pixels[y * r.width + x];
    }
    cairo_surface_mark_dirty(s);
    char path[512];
    snprintf(path, sizeof path, "%s/%s.png", dir, name);
    cairo_surface_write_to_png(s, path);
    cairo_surface_destroy(s);
    render_free(r);
}

static void test_the_items_are_buttons_of_the_toolbar(void) {
    TSFixture f = fixture(@"first");
    ASSERT_TRUE(f.item[0] && f.item[1] && f.item[2]);
    [f.window close];
}

static void test_selected_item_has_a_background_and_accent_picture_and_label(void) {
    TSFixture f = fixture(@"first");
    set_active(f, YES);
    maybe_dump(f, "selected-active");
    unsigned ink = rgb_of([NSColor labelColor]), accent = rgb_of([NSColor controlAccentColor]);
    CRRender sel = render_gtk_widget(f.item[0]);
    CRRender idle = render_gtk_widget(f.item[1]);
    ASSERT_TRUE(sel.pixels && idle.pixels);
    ASSERT_EQ(sel.width, idle.width);
    ASSERT_EQ(sel.height, idle.height);
    /* the background: the text colour at 9 % (11 % in a dark theme) over the window; a few points from the left
       edge, the middle, clear of the picture and the label */
    unsigned want = over_white(ink, is_dark(f) ? 0.11 : 0.09);
    ASSERT_TRUE(near_colour(render_pixel(sel, 3, sel.height / 2), want, 10));
    ASSERT_TRUE(render_pixel(sel, 3, sel.height / 2) != 0xffffff);
    ASSERT_EQ(render_pixel(idle, 3, idle.height / 2), 0xffffffu);
    /* rounded: the corner pixel is not covered, the middle of the top edge is */
    ASSERT_EQ(render_pixel(sel, 0, 0), 0xffffffu);
    ASSERT_TRUE(render_pixel(sel, sel.width / 2, 1) != 0xffffff);
    /* the picture is accent, and so is the label; the other item's are the text colour */
    int px, py;
    picture_middle(f.item[0], &px, &py);
    ASSERT_TRUE(near_colour(render_pixel(sel, px, py), accent, 6));
    ASSERT_TRUE(count_near(sel, accent, 40, py + 11) > 10); /* the label, below the picture */
    picture_middle(f.item[1], &px, &py);
    ASSERT_TRUE(near_colour(render_pixel(idle, px, py), ink, 6));
    ASSERT_EQ(count_near(idle, accent, 40, 0), 0);
    render_free(sel);
    render_free(idle);
    [f.window close];
}

static void test_a_picture_which_is_not_a_template_keeps_its_colours(void) {
    TSFixture f = fixture(@"colored");
    set_active(f, YES);
    unsigned accent = rgb_of([NSColor controlAccentColor]);
    CRRender r = render_gtk_widget(f.item[2]);
    int px, py;
    picture_middle(f.item[2], &px, &py);
    ASSERT_TRUE(near_colour(render_pixel(r, px, py), 0xff0000, 6));
    ASSERT_TRUE(count_near(r, accent, 40, py + 11) > 10); /* the label is accent */
    render_free(r);
    [f.window close];
}

static void test_the_background_follows_the_selection(void) {
    TSFixture f = fixture(@"first");
    set_active(f, YES);
    g_toolbar.selectedItemIdentifier = @"second";
    pump(20);
    CRRender a = render_gtk_widget(f.item[0]);
    CRRender b = render_gtk_widget(f.item[1]);
    ASSERT_EQ(render_pixel(a, 3, a.height / 2), 0xffffffu);
    ASSERT_TRUE(render_pixel(b, 3, b.height / 2) != 0xffffff);
    int px, py;
    picture_middle(f.item[0], &px, &py);
    ASSERT_TRUE(near_colour(render_pixel(a, px, py), rgb_of([NSColor labelColor]), 6));
    picture_middle(f.item[1], &px, &py);
    ASSERT_TRUE(near_colour(render_pixel(b, px, py), rgb_of([NSColor controlAccentColor]), 6));
    render_free(a);
    render_free(b);
    [f.window close];
}

static void test_a_click_selects_the_item_and_deselects_the_other(void) {
    TSFixture f = fixture(@"first");
    set_active(f, YES);
    _cr_gtk_test_click(f.item[1]);
    pump(20);
    ASSERT_TRUE([g_toolbar.selectedItemIdentifier isEqualToString:@"second"]);
    ASSERT_EQ(g_delegate.actions, 1);
    CRRender a = render_gtk_widget(f.item[0]);
    CRRender b = render_gtk_widget(f.item[1]);
    ASSERT_EQ(render_pixel(a, 3, a.height / 2), 0xffffffu);
    ASSERT_TRUE(render_pixel(b, 3, b.height / 2) != 0xffffff);
    ASSERT_TRUE(!_cr_gtk_has_class(f.item[0], "cr-selected"));
    ASSERT_TRUE(_cr_gtk_has_class(f.item[1], "cr-selected"));
    render_free(a);
    render_free(b);
    /* clicking the selected item keeps it selected */
    _cr_gtk_test_click(f.item[1]);
    pump(20);
    ASSERT_TRUE([g_toolbar.selectedItemIdentifier isEqualToString:@"second"]);
    ASSERT_TRUE(_cr_gtk_has_class(f.item[1], "cr-selected"));
    [f.window close];
}

static void test_a_window_which_is_not_active_has_no_accent(void) {
    TSFixture f = fixture(@"first");
    set_active(f, NO);
    maybe_dump(f, "selected-inactive");
    unsigned ink = rgb_of([NSColor labelColor]), accent = rgb_of([NSColor controlAccentColor]);
    CRRender sel = render_gtk_widget(f.item[0]);
    CRRender idle = render_gtk_widget(f.item[1]);
    ASSERT_EQ(count_near(sel, accent, 40, 0), 0);
    /* the background stays */
    ASSERT_TRUE(render_pixel(sel, 3, sel.height / 2) != 0xffffff);
    /* the template pictures and the labels at half strength (the selected one over its background) */
    int px, py;
    picture_middle(f.item[0], &px, &py);
    ASSERT_TRUE(near_colour(render_pixel(sel, px, py), mix(over_white(ink, is_dark(f) ? 0.11 : 0.09), ink, 0.5), 12));
    picture_middle(f.item[1], &px, &py);
    ASSERT_TRUE(near_colour(render_pixel(idle, px, py), over_white(ink, 0.5), 12));
    ASSERT_EQ(count_near(idle, ink, 30, 0), 0);
    render_free(sel);
    render_free(idle);
    /* a picture which is not a template keeps its colours there too */
    g_toolbar.selectedItemIdentifier = @"colored";
    pump(20);
    CRRender col = render_gtk_widget(f.item[2]);
    picture_middle(f.item[2], &px, &py);
    ASSERT_TRUE(near_colour(render_pixel(col, px, py), 0xff0000, 6));
    render_free(col);
    /* and the accent is back with the window */
    set_active(f, YES);
    g_toolbar.selectedItemIdentifier = @"first";
    pump(20);
    sel = render_gtk_widget(f.item[0]);
    picture_middle(f.item[0], &px, &py);
    ASSERT_TRUE(near_colour(render_pixel(sel, px, py), accent, 6));
    render_free(sel);
    [f.window close];
}

/* The background of an item becomes `colour`, within `tolerance`. GTK 4 draws a new state only with the next frame of the
   window, which comes late on a busy computer. */
static BOOL background_becomes(GtkWidget *item, unsigned colour, int tolerance) {
    unsigned got = 0;
    gint64 end = g_get_monotonic_time() + 5 * G_USEC_PER_SEC;
    do {
        pump(10);
        CRRender r = render_gtk_widget(item);
        got = render_pixel(r, 3, r.height / 2);
        render_free(r);
        if (render_colour_distance(got, colour) <= tolerance) return YES;
    } while (g_get_monotonic_time() < end);
    return near_colour(got, colour, tolerance);
}

static void test_an_item_under_the_pointer_or_pressed_has_a_lighter_background(void) {
    TSFixture f = fixture(@"first");
    set_active(f, YES);
    unsigned ink = rgb_of([NSColor labelColor]);
    unsigned hover = over_white(ink, 0.07), pressed = over_white(ink, 0.14);
    /* (the three can be told apart: each is waited for, and the one before must not count for it) */
    ASSERT_TRUE(render_colour_distance(hover, pressed) > 20 && render_colour_distance(hover, 0xffffff) > 20);
    gtk_widget_set_state_flags(f.item[1], GTK_STATE_FLAG_PRELIGHT, FALSE);
    ASSERT_TRUE(background_becomes(f.item[1], hover, 10));
    gtk_widget_unset_state_flags(f.item[1], GTK_STATE_FLAG_PRELIGHT);
    gtk_widget_set_state_flags(f.item[1], GTK_STATE_FLAG_ACTIVE | GTK_STATE_FLAG_PRELIGHT, FALSE);
    ASSERT_TRUE(background_becomes(f.item[1], pressed, 10));
    gtk_widget_unset_state_flags(f.item[1], GTK_STATE_FLAG_ACTIVE | GTK_STATE_FLAG_PRELIGHT);
    ASSERT_TRUE(background_becomes(f.item[1], 0xffffff, 0));
    [f.window close];
}

/* The contrast of two colours as WCAG defines it: 1 (the same) to 21 (black and white) */
static double luminance_of(unsigned colour) {
    const double weight[3] = { 0.0722, 0.7152, 0.2126 }; /* blue, green, red */
    double sum = 0;
    for (int i = 0; i < 3; i++) {
        double c = ((colour >> (8 * i)) & 255) / 255.0;
        sum += weight[i] * (c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4));
    }
    return sum;
}

static double contrast(unsigned a, unsigned b) {
    double la = luminance_of(a), lb = luminance_of(b);
    return (MAX(la, lb) + 0.05) / (MIN(la, lb) + 0.05);
}

/* Waits until the library has taken over the colours of the light or the dark theme */
static BOOL theme_becomes(BOOL dark) {
    gint64 end = g_get_monotonic_time() + 5 * G_USEC_PER_SEC;
    while ((luminance_of(rgb_of([NSColor labelColor])) > 0.5) != dark && g_get_monotonic_time() < end) pump(10);
    pump(700); /* (it reads them a second time 500 ms later) */
    return (luminance_of(rgb_of([NSColor labelColor])) > 0.5) == dark;
}

/* The theme changes to its dark variant while the window is open. A theme's accent colour is for a background: on the
   dark window the picture and the label have a lighter shade which can be read. The black shadow which the theme gives
   the text and the picture of a button in a frame is not there. */
static void test_in_a_dark_theme_the_items_can_be_read_and_have_no_shadow(void) {
    render_prepare_colours();
    TSFixture f = fixture(@"first");
    set_active(f, YES);
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    BOOL dark = theme_becomes(YES);
    set_active(f, YES);
    maybe_dump(f, "selected-dark");
    unsigned ink = rgb_of([NSColor labelColor]), window = rgb_of([NSColor windowBackgroundColor]);
    unsigned accent = mix(rgb_of([NSColor controlAccentColor]), 0xffffff, 0.6);
    CRRender sel = render_gtk_widget(f.item[0]);
    CRRender idle = render_gtk_widget(f.item[1]);
    int px, py, qx, qy;
    picture_middle(f.item[0], &px, &py);
    picture_middle(f.item[1], &qx, &qy);
    unsigned selectedPicture = render_pixel(sel, px, py), picture = render_pixel(idle, qx, qy);
    int label = count_near(sel, accent, 40, py + 11);
    /* rendered over white, the text and the pictures are light: only a shadow is dark */
    int shadow = count_near(sel, 0x000000, 250, 0) + count_near(idle, 0x000000, 250, 0);
    render_free(sel);
    render_free(idle);
    [f.window close];
    NSApp.appearance = nil;
    ASSERT_TRUE(theme_becomes(NO));
    ASSERT_TRUE(dark);
    ASSERT_TRUE(near_colour(selectedPicture, accent, 6));
    ASSERT_TRUE(near_colour(picture, ink, 6));
    ASSERT_TRUE(label > 10);
    ASSERT_TRUE(contrast(accent, mix(window, ink, 0.11)) > 4.0);
    ASSERT_EQ(shadow, 0);
}

void run_toolbar_select_tests(void) {
    RUN_TEST(test_the_items_are_buttons_of_the_toolbar);
    RUN_TEST(test_selected_item_has_a_background_and_accent_picture_and_label);
    RUN_TEST(test_a_picture_which_is_not_a_template_keeps_its_colours);
    RUN_TEST(test_the_background_follows_the_selection);
    RUN_TEST(test_a_click_selects_the_item_and_deselects_the_other);
    RUN_TEST(test_a_window_which_is_not_active_has_no_accent);
    RUN_TEST(test_an_item_under_the_pointer_or_pressed_has_a_lighter_background);
    RUN_TEST(test_in_a_dark_theme_the_items_can_be_read_and_have_no_shadow);
}
