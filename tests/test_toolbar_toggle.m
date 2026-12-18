/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The sidebar button of a toolbar (the standard item NSToolbarToggleSidebarItemIdentifier, which the delegate does not
 * provide) looks like a button of deadbeef's transport control (an NSSegmentedControl of the toolbar: rounded style,
 * momentary, 24 pt wide template-image segments): the same size, the same style classes and the same border and
 * background pixels (both idle); only the glyph differs. A click on it still sends -toggleSidebar: down the responder
 * chain.
 * Suite "toolbartoggle" (--suite=toolbartoggle).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/_CRAppKitInternal.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

/* a transport-like glyph: a template picture, drawn as a filled square (the shape does not matter here) */
static NSImage *glyph(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSColor blackColor] setFill];
        NSRectFill(NSInsetRect(r, 4, 4));
        return YES;
    }];
    image.template = YES;
    return image;
}

@interface TTDelegate : NSObject <NSToolbarDelegate, NSWindowDelegate>
@property (nonatomic, strong) NSSegmentedControl *transport;
@property (nonatomic) int toggles;
@end

@implementation TTDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ NSToolbarToggleSidebarItemIdentifier, @"transport" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    if (![ident isEqualToString:@"transport"]) return nil; /* the toggle is the system's */
    /* the construction of MainWindowController.m of deadbeef */
    NSSegmentedControl *bar = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 130, 24)];
    bar.segmentStyle = NSSegmentStyleRounded;
    bar.trackingMode = NSSegmentSwitchTrackingMomentary;
    bar.segmentCount = 5;
    for (NSInteger i = 0; i < 5; i++) {
        [bar setImage:glyph() forSegment:i];
        [bar setImageScaling:NSImageScaleProportionallyUpOrDown forSegment:i];
        [bar setWidth:24 forSegment:i];
    }
    self.transport = bar;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
    item.view = bar;
    return item;
}
- (void)toggleSidebar:(id)sender { (void)sender; self.toggles++; }
@end

/* the widget with the class, in the tree below w */
static GtkWidget *find_with_class(GtkWidget *w, const char *name) {
    if (_cr_gtk_has_class(w, name)) return w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) {
        GtkWidget *f = find_with_class(c, name);
        if (f) return f;
    }
    return NULL;
}

/* the style classes of a widget, sorted, as one string */
static NSString *classes_of(GtkWidget *w) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
#if CR_GTK == 3
    GList *list = gtk_style_context_list_classes(gtk_widget_get_style_context(w));
    for (GList *l = list; l; l = l->next) [names addObject:@((const char *)l->data)];
    g_list_free(list);
#else
    char **v = gtk_widget_get_css_classes(w);
    for (char **p = v; p && *p; p++) [names addObject:@(*p)];
    g_strfreev(v);
#endif
    return [[names sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "];
}

static unsigned render_pixel(GtkWidget *w, int x, int y) {
    int width = gtk_widget_get_allocated_width(w), height = gtk_widget_get_allocated_height(w);
    cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, width, height);
    cairo_t *cr = cairo_create(surface);
#if CR_GTK == 3
    gtk_widget_draw(w, cr);
#else
    GdkPaintable *paintable = gtk_widget_paintable_new(w);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, snapshot, width, height);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    if (node) {
        gsk_render_node_draw(node, cr);
        gsk_render_node_unref(node);
    }
    g_object_unref(paintable);
#endif
    cairo_destroy(cr);
    cairo_surface_flush(surface);
    unsigned pixel = 0;
    if (x >= 0 && y >= 0 && x < width && y < height) {
        const unsigned char *data = cairo_image_surface_get_data(surface);
        int stride = cairo_image_surface_get_stride(surface);
        pixel = *(const unsigned *)(data + y * stride + x * 4);
    }
    cairo_surface_destroy(surface);
    return pixel;
}

typedef struct {
    __unsafe_unretained NSWindow *window;
    GtkWidget *toggle;    /* the button of the sidebar item */
    GtkWidget *transport; /* a button of the transport control */
} TTFixture;

static TTDelegate *g_delegate;
static NSToolbar *g_toolbar;

static TTFixture fixture(void) {
    [NSApplication sharedApplication];
    g_delegate = [[TTDelegate alloc] init];
    g_toolbar = [[NSToolbar alloc] initWithIdentifier:@"ToolbarToggleTest"];
    g_toolbar.delegate = g_delegate;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.delegate = g_delegate;
    window.toolbar = g_toolbar;
    [window makeKeyAndOrderFront:nil];
    pump(60);
    GtkWidget *top = [window _gtkWindowWidget];
    TTFixture f = { window, NULL, NULL };
    GtkWidget *t = find_with_class(top, "cr-sidebar-toggle");
    if (t && !GTK_IS_BUTTON(t)) t = _cr_gtk_first_child(t); /* a control of segments: its first one */
    f.toggle = t;
    GtkWidget *bar = [g_delegate.transport _gtkWidget];
    f.transport = bar ? _cr_gtk_first_child(bar) : NULL;
    return f;
}

static void test_the_toggle_has_the_size_of_a_transport_button(void) {
    TTFixture f = fixture();
    ASSERT_TRUE(f.toggle != NULL);
    ASSERT_TRUE(f.transport != NULL);
    double x, y, tw, th, bw, bh;
    ASSERT_TRUE(_cr_gtk_test_bounds(f.toggle, f.toggle, &x, &y, &tw, &th));
    ASSERT_TRUE(_cr_gtk_test_bounds(f.transport, f.transport, &x, &y, &bw, &bh));
    ASSERT_TRUE(bw > 0 && bh > 0);
#if CR_GTK == 3
    ASSERT_TRUE(tw == bw);
#else
    /* the first segment of a linked box of GTK 4 (Adwaita) has no right border: the shared edge of its neighbour */
    ASSERT_TRUE(tw - bw >= 0 && tw - bw <= 1);
#endif
    ASSERT_TRUE(th == bh);
    [f.window close];
}

static void test_the_toggle_has_the_style_classes_of_a_transport_button(void) {
    TTFixture f = fixture();
    ASSERT_TRUE(f.toggle != NULL && f.transport != NULL);
    ASSERT_TRUE([classes_of(f.toggle) isEqualToString:classes_of(f.transport)]);
    GtkWidget *tp = gtk_widget_get_parent(f.toggle), *bp = gtk_widget_get_parent(f.transport);
    ASSERT_TRUE(tp != NULL && bp != NULL);
    ASSERT_TRUE(_cr_gtk_has_class(tp, "linked") && _cr_gtk_has_class(bp, "linked"));
    ASSERT_TRUE(_cr_gtk_has_class(tp, "cr-segmented") && _cr_gtk_has_class(bp, "cr-segmented"));
    [f.window close];
}

static void test_the_toggle_draws_the_border_and_background_of_a_transport_button(void) {
    TTFixture f = fixture();
    ASSERT_TRUE(f.toggle != NULL && f.transport != NULL);
    int tw = gtk_widget_get_allocated_width(f.toggle), th = gtk_widget_get_allocated_height(f.toggle);
    int bw = gtk_widget_get_allocated_width(f.transport), bh = gtk_widget_get_allocated_height(f.transport);
    /* the top edge (border), the left edge (border), a point left of the glyph (background) */
    ASSERT_EQ(render_pixel(f.toggle, tw / 2, 0), render_pixel(f.transport, bw / 2, 0));
    ASSERT_EQ(render_pixel(f.toggle, 0, th / 2), render_pixel(f.transport, 0, bh / 2));
    ASSERT_EQ(render_pixel(f.toggle, 2, th / 2), render_pixel(f.transport, 2, bh / 2));
    ASSERT_EQ(render_pixel(f.toggle, tw / 2, th - 1), render_pixel(f.transport, bw / 2, bh - 1));
    [f.window close];
}

static void test_a_click_on_the_toggle_sends_toggle_sidebar(void) {
    TTFixture f = fixture();
    ASSERT_TRUE(f.toggle != NULL);
    _cr_gtk_test_click(f.toggle);
    pump(20);
    ASSERT_EQ(g_delegate.toggles, 1);
    _cr_gtk_test_click(f.toggle);
    pump(20);
    ASSERT_EQ(g_delegate.toggles, 2);
    [f.window close];
}

void run_toolbar_toggle_tests(void) {
    RUN_TEST(test_the_toggle_has_the_size_of_a_transport_button);
    RUN_TEST(test_the_toggle_has_the_style_classes_of_a_transport_button);
    RUN_TEST(test_the_toggle_draws_the_border_and_background_of_a_transport_button);
    RUN_TEST(test_a_click_on_the_toggle_sends_toggle_sidebar);
}
