/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Text which does not fit (suite "truncation"; --suite=truncation, part of the Windows test program too). On macOS a
 * label, a table cell, a button, a pop-up button and a segment whose title is too long end it with an ellipsis (at the
 * tail, at the head or in the middle, as the line break mode says; the default mode of a label is clipping, which cuts
 * the text without one). Checked on pixels (tests/render_view.h): the ink of each control stays inside the control, and
 * the dots of an ellipsis are where the mode puts them. CR_TEST_SHOTS (a folder) gets truncation-<win|gtk3|gtk4>.png, a
 * picture of all the controls, for looking at.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include "render_view.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#import "win32/test_png.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(80);
#else
    for (int i = 0; i < 40; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

/* (no punctuation, so that nothing but an ellipsis makes dots at the baseline) */
static NSString *const kLongText = @"Quick brown foxes jump over lazy dogs without stopping";

/* where the ellipsis is: none, at the tail, at the head, in the middle; kAny: somewhere (a control with an arrow or a
   divider has ink after the text); kSkip: not checked */
enum { kNone = 0, kTail = 1, kHead = 2, kMiddle = 3, kAny = 4, kSkip = 5 };

static const char *kind_name(int kind) {
    switch (kind) {
    case kTail: return "tail";
    case kHead: return "head";
    case kMiddle: return "middle";
    case kNone: return "none";
    case kAny: return "any";
    default: return "-";
    }
}

typedef struct {
    int inkCount;
    int minX, maxX;      /* of the ink, in the pixels of the picture */
    int dots;            /* the groups of columns which look like the dots of an ellipsis */
    int kind;            /* where they are */
} Analysis;

static int luminance(unsigned p) {
    return (int)(((p >> 16) & 255) * 30 + ((p >> 8) & 255) * 59 + (p & 255) * 11) / 100;
}

/* The dark pixels in `area` (a little inside the control, so that its border and its edges are not read as text) and the
   dots of an ellipsis among them: groups of one to three columns, at most three rows high, which end on the baseline (the
   row where most of the columns of the ink end); three of them close together are an ellipsis */
static Analysis analyse(CRRender r, NSRect area) {
    Analysis a = { 0, 100000, -1, 0, kNone };
    int x0 = (int)floor(area.origin.x), x1 = (int)ceil(NSMaxX(area));
    int y0 = (int)floor(area.origin.y), y1 = (int)ceil(NSMaxY(area));
    int width = x1 - x0;
    if (width <= 0 || width > 2000) return a;
    int *top = calloc((size_t)width, sizeof(int)), *bottom = calloc((size_t)width, sizeof(int));
    int *histogram = calloc((size_t)(r.height + 1), sizeof(int));
    for (int x = x0; x < x1; x++) {
        top[x - x0] = -1;
        bottom[x - x0] = -1;
        for (int y = y0; y < y1; y++) {
            if (luminance(render_pixel(r, x, y)) > 200) continue; /* (the faint edge of a dot too) */
            if (top[x - x0] < 0) top[x - x0] = y;
            bottom[x - x0] = y;
            a.inkCount++;
        }
        if (top[x - x0] >= 0) {
            if (x < a.minX) a.minX = x;
            if (x > a.maxX) a.maxX = x;
            histogram[bottom[x - x0]]++;
        }
    }
    int baseline = 0;
    for (int y = 0; y < r.height; y++) if (histogram[y] > histogram[baseline]) baseline = y;
    /* the groups of columns of the dots */
    int starts[64], ends[64], count = 0;
#define DOT_COLUMN(i) (top[i] >= 0 && bottom[i] == baseline && bottom[i] - top[i] <= 3)
    /* (a dot which touches a letter has a faint edge, a row off the baseline) */
#define DOT_NEAR(i) (top[i] >= 0 && abs(bottom[i] - baseline) <= 1 && bottom[i] - top[i] <= 3)
    int x = x0;
    while (x < x1 && count < 64) {
        if (!DOT_COLUMN(x - x0)) { x++; continue; }
        int start = x;
        while (x < x1 && DOT_COLUMN(x - x0)) x++;
        if (x - start <= 3) { starts[count] = start; ends[count] = x - 1; count++; }
    }
    /* three groups the same distance apart (an ellipsis is three equal dots); the end of the ink says where */
    for (int i = 0; i + 2 < count; i++) {
        int gap1 = starts[i + 1] - ends[i], gap2 = starts[i + 2] - ends[i + 1];
        if (gap1 > 6 || gap2 > 6 || abs(gap1 - gap2) > 1) continue;
        a.dots = 3;
        int kind = kMiddle;
        if (ends[i + 2] >= a.maxX - 3) kind = kTail;
        else if (starts[i] <= a.minX + 3) kind = kHead;
        if (a.kind == kNone || kind != kMiddle) a.kind = kind;
        if (kind != kMiddle) break;
    }
    /* at the head the third dot can touch the letter after it: two dots at the beginning of the ink are enough */
    if (a.kind == kNone && a.maxX >= 0) {
        int low = 0;
        for (int x2 = a.minX; x2 <= a.minX + 8 && x2 < x1; x2++) {
            if (DOT_NEAR(x2 - x0)) low++;
        }
        if (low >= 3) {
            a.dots = 2;
            a.kind = kHead;
        }
    }
#undef DOT_COLUMN
#undef DOT_NEAR
    free(top);
    free(bottom);
    free(histogram);
    return a;
}

/* --- The controls --- */

@interface TruncSource : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate>
@property (nonatomic, copy) NSAttributedString *attributed; /* the value of the first row when it is set */
@end

@implementation TruncSource
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { (void)t; return 1; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    (void)t; (void)c; (void)row;
    return self.attributed ?: kLongText;
}
- (NSInteger)outlineView:(NSOutlineView *)o numberOfChildrenOfItem:(id)item { (void)o; return item ? 0 : 1; }
- (id)outlineView:(NSOutlineView *)o child:(NSInteger)i ofItem:(id)item { (void)o; (void)i; (void)item; return @"row"; }
- (BOOL)outlineView:(NSOutlineView *)o isItemExpandable:(id)item { (void)o; (void)item; return NO; }
- (id)outlineView:(NSOutlineView *)o objectValueForTableColumn:(NSTableColumn *)c byItem:(id)item {
    (void)o; (void)c; (void)item;
    return self.attributed ?: kLongText;
}
@end

/* The same, with views: a table whose delegate makes the views of the cells */
@interface TruncViewSource : TruncSource
@end

@implementation TruncViewSource
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    (void)t; (void)c; (void)row;
    NSTextField *field = [NSTextField labelWithString:@""];
    if (self.attributed) field.attributedStringValue = self.attributed; else field.stringValue = kLongText;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    return field;
}
@end

static NSAttributedString *bold_text(void) {
    return [[NSAttributedString alloc] initWithString:kLongText
                                           attributes:@{ NSFontAttributeName : [NSFont boldSystemFontOfSize:13.0] }];
}

static NSAttributedString *bold_text_with_tail(void) {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    return [[NSAttributedString alloc] initWithString:kLongText
                                           attributes:@{ NSFontAttributeName : [NSFont boldSystemFontOfSize:13.0],
                                                         NSParagraphStyleAttributeName : style }];
}

static NSAttributedString *two_runs_text(void) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] init];
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"Quick brown foxes jump "
        attributes:@{ NSFontAttributeName : [NSFont boldSystemFontOfSize:13.0] }]];
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"over lazy dogs without stopping"
        attributes:@{ NSFontAttributeName : [NSFont systemFontOfSize:13.0] }]];
    return s;
}

static NSTextField *label_with_mode(NSUInteger mode) {
    NSTextField *label = [NSTextField labelWithString:kLongText];
    label.lineBreakMode = mode;
    return label;
}

static NSView *scrolled(NSView *document, NSTableColumn *column) {
    (void)column;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 160, 30)];
    scroll.documentView = document;
    scroll.hasVerticalScroller = NO;
    scroll.borderType = NSNoBorder;
    return scroll;
}

static NSMutableArray *g_sources; /* the data sources (a table keeps its delegate and data source weakly) */

static NSView *table_with(NSAttributedString *value, BOOL viewBased) {
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 160, 30)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    column.width = 120;
    [table addTableColumn:column];
    table.headerView = nil;
    table.rowHeight = 24;
    TruncSource *source = viewBased ? [TruncViewSource new] : [TruncSource new];
    source.attributed = value;
    table.dataSource = source;
    table.delegate = source;
    if (!g_sources) g_sources = [NSMutableArray array];
    [g_sources addObject:source];
    return scrolled(table, column);
}

static NSView *outline_with(NSAttributedString *value) {
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 160, 30)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    column.width = 120;
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    outline.headerView = nil;
    outline.rowHeight = 24;
    TruncSource *source = [TruncSource new];
    source.attributed = value;
    outline.dataSource = source;
    outline.delegate = source;
    if (!g_sources) g_sources = [NSMutableArray array];
    [g_sources addObject:source];
    return scrolled(outline, column);
}

typedef struct {
    const char *name;
    NSView *(^make)(void);
    int expected;     /* where the ellipsis is */
    CGFloat height;
} Case;

static NSView *button_titled(void) {
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 160, 28)];
    b.title = kLongText;
    b.bezelStyle = NSBezelStyleRounded;
    return b;
}

static NSView *popup_titled(void) {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 160, 26) pullsDown:NO];
    [p addItemWithTitle:kLongText];
    return p;
}

static NSView *segmented_titled(void) {
    NSSegmentedControl *s = [NSSegmentedControl segmentedControlWithLabels:@[ kLongText, @"b" ]
                                                              trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                    target:nil action:nil];
    s.frame = NSMakeRect(0, 0, 160, 26);
    return s;
}

static NSView *checkbox_titled(void) {
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 160, 22)];
    [b setButtonType:NSButtonTypeSwitch];
    b.title = kLongText;
    return b;
}

#define LABEL_FRAME NSMakeRect(0, 0, 160, 20)

static NSView *framed_label(NSTextField *label) {
    label.frame = LABEL_FRAME;
    return label;
}

typedef struct {
    Case c;
    NSView *view;
    Analysis a;
} Row;

#define NCASES 21

static void fill_cases(Case *cs) {
    int i = 0;
    cs[i++] = (Case){ "label, tail", ^NSView *{ return framed_label(label_with_mode(NSLineBreakByTruncatingTail)); }, kTail, 20 };
    cs[i++] = (Case){ "label, head", ^NSView *{ return framed_label(label_with_mode(NSLineBreakByTruncatingHead)); }, kHead, 20 };
    cs[i++] = (Case){ "label, middle", ^NSView *{ return framed_label(label_with_mode(NSLineBreakByTruncatingMiddle)); }, kMiddle, 20 };
    cs[i++] = (Case){ "label, default (clipping)", ^NSView *{ return framed_label([NSTextField labelWithString:kLongText]); }, kNone, 20 };
    cs[i++] = (Case){ "label, clipping", ^NSView *{ return framed_label(label_with_mode(NSLineBreakByClipping)); }, kNone, 20 };
    cs[i++] = (Case){ "label, tail, bold attributed string (one run)", ^NSView *{
        NSTextField *l = [NSTextField labelWithString:@""];
        l.attributedStringValue = bold_text();
        l.lineBreakMode = NSLineBreakByTruncatingTail;
        return framed_label(l); }, kTail, 20 };
    cs[i++] = (Case){ "label, bold attributed string whose paragraph style truncates at the tail", ^NSView *{
        NSTextField *l = [NSTextField labelWithString:@""];
        l.attributedStringValue = bold_text_with_tail();
        return framed_label(l); }, kTail, 20 };
    cs[i++] = (Case){ "label, tail, attributed string of two runs", ^NSView *{
        NSTextField *l = [NSTextField labelWithString:@""];
        l.lineBreakMode = NSLineBreakByTruncatingTail;
        l.attributedStringValue = two_runs_text();
        return framed_label(l); }, kTail, 20 };
    cs[i++] = (Case){ "label, head, attributed string of two runs", ^NSView *{
        NSTextField *l = [NSTextField labelWithString:@""];
        l.lineBreakMode = NSLineBreakByTruncatingHead;
        l.attributedStringValue = two_runs_text();
        return framed_label(l); }, kHead, 20 };
    cs[i++] = (Case){ "label, middle, attributed string of two runs", ^NSView *{
        NSTextField *l = [NSTextField labelWithString:@""];
        l.lineBreakMode = NSLineBreakByTruncatingMiddle;
        l.attributedStringValue = two_runs_text();
        return framed_label(l); }, kMiddle, 20 };
    cs[i++] = (Case){ "label, tail, set before the text", ^NSView *{
        NSTextField *l = [NSTextField labelWithString:@""];
        l.lineBreakMode = NSLineBreakByTruncatingTail;
        l.stringValue = kLongText;
        return framed_label(l); }, kTail, 20 };
    cs[i++] = (Case){ "table (cells), plain value", ^NSView *{ return table_with(nil, NO); }, kAny, 30 };
    cs[i++] = (Case){ "table (cells), bold attributed value", ^NSView *{ return table_with(bold_text(), NO); }, kAny, 30 };
    cs[i++] = (Case){ "table (views), plain label with tail", ^NSView *{ return table_with(nil, YES); }, kAny, 30 };
    cs[i++] = (Case){ "table (views), bold attributed label with tail", ^NSView *{ return table_with(bold_text(), YES); }, kAny, 30 };
    cs[i++] = (Case){ "outline, plain value", ^NSView *{ return outline_with(nil); }, kAny, 30 };
    cs[i++] = (Case){ "outline, bold attributed value", ^NSView *{ return outline_with(bold_text()); }, kAny, 30 };
    cs[i++] = (Case){ "button", ^NSView *{ return button_titled(); }, kAny, 28 };
    cs[i++] = (Case){ "check box", ^NSView *{ return checkbox_titled(); }, kSkip, 22 };
#ifdef _WIN32
    /* (the native combo box cuts the title it shows at the edge) */
    cs[i++] = (Case){ "pop-up button", ^NSView *{ return popup_titled(); }, kSkip, 26 };
#else
    cs[i++] = (Case){ "pop-up button", ^NSView *{ return popup_titled(); }, kAny, 26 };
#endif
    cs[i++] = (Case){ "segmented control", ^NSView *{ return segmented_titled(); }, kAny, 26 };
}

#ifdef _WIN32
/* What the window shows (the native controls are windows of their own, which the painting of the peers leaves out): the
   client area, from the device context of the window */
static CRRender capture_window(NSWindow *window) {
    CRRender r = { 0, 0, NULL };
    HWND hwnd = _cr_win32_window_hwnd(window);
    RECT client, outer;
    POINT origin = { 0, 0 };
    GetClientRect(hwnd, &client);
    GetWindowRect(hwnd, &outer);
    ClientToScreen(hwnd, &origin);
    CGContextRef shot = CGBitmapContextCreateARGB32((size_t)client.right, (size_t)client.bottom);
    CGImageRef image = CGBitmapContextCreateImage(shot);
    HDC memory = CreateCompatibleDC(NULL);
    HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(image));
    HDC dc = GetWindowDC(hwnd);
    BitBlt(memory, 0, 0, client.right, client.bottom, dc, origin.x - outer.left, origin.y - outer.top, SRCCOPY);
    ReleaseDC(hwnd, dc);
    GdiFlush();
    SelectObject(memory, old);
    DeleteDC(memory);
    size_t stride;
    unsigned char *pixels = _cr_image_pixels(image, &stride);
    r.width = client.right;
    r.height = client.bottom;
    r.pixels = calloc((size_t)r.width * (size_t)r.height, sizeof(unsigned));
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            r.pixels[(size_t)y * (size_t)r.width + (size_t)x] = *(unsigned *)(pixels + (size_t)y * stride + (size_t)x * 4) & 0xffffff;
        }
    }
    CGImageRelease(image);
    CGContextRelease(shot);
    return r;
}
#endif

static void save_picture(CRRender r, const char *name) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder || !r.pixels) return;
    char path[1024];
#ifdef _WIN32
    snprintf(path, sizeof(path), "%s/truncation-%s.png", folder, name);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    unsigned *copy = malloc((size_t)r.width * (size_t)r.height * 4);
    for (size_t i = 0; i < (size_t)r.width * (size_t)r.height; i++) copy[i] = r.pixels[i] | 0xff000000u;
    CGContextRef context = CGBitmapContextCreate(copy, (size_t)r.width, (size_t)r.height, 8, (size_t)r.width * 4, space,
                                                 kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    CGImageRef image = CGBitmapContextCreateImage(context);
    NSData *png = png_data(image);
    [png writeToFile:[NSString stringWithUTF8String:path] atomically:YES];
    CGImageRelease(image);
    CGContextRelease(context);
    free(copy);
#else
    snprintf(path, sizeof(path), "%s/truncation-%s.png", folder, name);
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)r.pixels, CAIRO_FORMAT_RGB24, r.width,
                                                             r.height, r.width * 4);
    cairo_surface_write_to_png(s, path);
    cairo_surface_destroy(s);
#endif
}

static const char *platform_name(void) {
#ifdef _WIN32
    return "win";
#elif CR_GTK == 4
    return "gtk4";
#else
    return "gtk3";
#endif
}

#ifndef _WIN32
/* For finding out where a text is cut (CR_TRUNC_DEBUG): the labels of a widget tree, with their sizes and those of their
   parents */
static void debug_labels(GtkWidget *w, GtkWidget *root) {
    if (GTK_IS_LABEL(w)) {
        double x = 0, y = 0, wd = 0, ht = 0;
        _cr_gtk_test_bounds(w, root, &x, &y, &wd, &ht);
        fprintf(stderr, "  LABEL '%.18s' x=%g w=%g ellipsize=%d chain:", gtk_label_get_text(GTK_LABEL(w)), x, wd,
                (int)gtk_label_get_ellipsize(GTK_LABEL(w)));
        for (GtkWidget *p = gtk_widget_get_parent(w); p && p != root; p = gtk_widget_get_parent(p)) {
            double px = 0, py = 0, pw = 0, ph = 0;
            _cr_gtk_test_bounds(p, root, &px, &py, &pw, &ph);
            fprintf(stderr, " %s[x=%g w=%g]", G_OBJECT_TYPE_NAME(p), px, pw);
        }
        fprintf(stderr, "\n");
    }
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) debug_labels(c, root);
}
#endif

/* All the controls in one window, one under the other; each is analysed on its own rows of the picture */
static void run_matrix(Case *cases, int count, Analysis *out, CRRender *picture, __unsafe_unretained NSView **views) {
    [NSApplication sharedApplication];
    render_prepare_colours();
    CGFloat total = 8.0;
    for (int i = 0; i < count; i++) total += cases[i].height + 8.0;
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, total)];
    CGFloat y = total;
    for (int i = 0; i < count; i++) {
        NSView *v = cases[i].make();
        y -= cases[i].height + 8.0;
        v.frame = NSMakeRect(20, y, 160, cases[i].height);
        [root addSubview:v];
        views[i] = v;
    }
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, total)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = root;
    [window makeKeyAndOrderFront:nil];
    pump();
    [root setNeedsDisplay:YES];
    pump();
#ifdef _WIN32
    CRRender r = capture_window(window);
#else
    CRRender r = render_view(root);
#endif
    *picture = r;
    for (int i = 0; i < count; i++) {
        NSRect rect = render_rect_of(root, views[i], views[i].bounds);
        /* a little inside: the border of a button and the edge of a scroll view are not text. A label has neither, and
           its text reaches nearly to its edges: the last dot of an ellipsis may be there */
        CGFloat inside = strncmp(cases[i].name, "label", 5) == 0 ? 1 : 5;
        out[i] = analyse(r, NSInsetRect(rect, inside, 3));
#ifndef _WIN32
        if (getenv("CR_TRUNC_DEBUG")) {
            fprintf(stderr, "  CASE %s\n", cases[i].name);
            debug_labels([views[i] _gtkWidget], [views[i] _gtkWidget]);
        }
#endif
    }
    [window close];
}

/* The window with all the controls is made once (it is the picture too) */
static Case g_cases[NCASES];
static Analysis g_found[NCASES];

static void make_matrix(void) {
    static BOOL made;
    if (made) return;
    made = YES;
    __unsafe_unretained NSView *views[NCASES];
    CRRender picture = { 0, 0, NULL };
    fill_cases(g_cases);
    run_matrix(g_cases, NCASES, g_found, &picture, views);
    save_picture(picture, platform_name());
    render_free(picture);
    for (int i = 0; i < NCASES; i++) {
        fprintf(stderr, "  TRUNC %-4s %-70s expected %-6s found %-6s ink x %d..%d dots %d\n", platform_name(), g_cases[i].name,
                kind_name(g_cases[i].expected), kind_name(g_found[i].kind), g_found[i].inkCount ? g_found[i].minX : -1,
                g_found[i].maxX, g_found[i].dots);
    }
}

/* The controls from `first` up to `end`: the ellipsis is where the case says (a control which does not have it cut the text
   at the edge) */
static void check_cases(int first, int end) {
    make_matrix();
    for (int i = first; i < end; i++) {
        int expected = g_cases[i].expected;
        Analysis a = g_found[i];
        BOOL ok = YES;
        if (expected == kSkip) continue;
        if (a.inkCount == 0) ok = NO; /* (nothing shown at all) */
        else if (expected == kAny) ok = a.dots >= 2;
        else if (expected == kNone) ok = a.dots == 0;
        else ok = a.kind == expected;
        if (!ok) {
            fprintf(stderr, "  FAIL %s:%d: %s: ellipsis %s expected, %s found\n", __FILE__, __LINE__, g_cases[i].name,
                    kind_name(expected), a.inkCount ? kind_name(a.kind) : "no text");
            g_current_test_failed = 1;
        }
    }
}

static void test_truncation_labels_end_with_an_ellipsis_where_the_mode_says(void) {
    check_cases(0, 11);
}

static void test_truncation_the_cells_of_tables_and_outlines_end_with_an_ellipsis(void) {
    check_cases(11, 17);
}

static void test_truncation_buttons_and_segments_end_with_an_ellipsis(void) {
    check_cases(17, NCASES);
}

/* CR_TEST_SHOTS (a folder): truncation-<win|gtk3|gtk4>.png, a picture of all the controls, is written there */
static void test_truncation_picture_of_the_controls(void) {
    if (!getenv("CR_TEST_SHOTS")) SKIP_TEST("CR_TEST_SHOTS is not set");
    make_matrix();
}

void run_truncation_tests(void) {
    printf("\n=== truncation ===\n");
    RUN_TEST(test_truncation_labels_end_with_an_ellipsis_where_the_mode_says);
    RUN_TEST(test_truncation_the_cells_of_tables_and_outlines_end_with_an_ellipsis);
    RUN_TEST(test_truncation_buttons_and_segments_end_with_an_ellipsis);
    RUN_TEST(test_truncation_picture_of_the_controls);
}
