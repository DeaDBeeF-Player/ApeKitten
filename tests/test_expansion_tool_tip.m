/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Expansion tool tips (suite "expansiontip", on every backend): the whole text of a label which is cut off shows over the
 * label while the pointer rests there (NSTextField.allowsExpansionToolTips). Checked with the tool tip of the toolkit
 * itself: its text, and where it is. The pointer is moved through the shared dispatch (_CREvents.h).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CREvents.h"
#import "../ApeKitten/AppKit/_CRExpansionToolTip.h"
#include "render_view.h"
#include <math.h>
#ifdef _WIN32
#include <commctrl.h>
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#endif

static NSString *const kLong = @"A text which is much too long for the label it is in";

static void wait_ms(int ms) {
#ifdef _WIN32
    DWORD end = GetTickCount() + (DWORD)ms;
    while ((LONG)(end - GetTickCount()) > 0) _CRPlatformPumpMainLoop(10);
#else
    gint64 end = g_get_monotonic_time() + ms * 1000;
    while (g_get_monotonic_time() < end) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

/* The tool tip as the toolkit has it: NO if none shows. The left edge of its text and the middle of its height, in points
   from the top left of the view. */
static BOOL tool_tip(NSView *view, NSString **text, double *left, double *middle) {
#ifdef _WIN32
    _CRWin32View *peer = _cr_win32_view([view _peer]);
    _CRWin32Window *w = _cr_win32_view_window(peer);
    if (!w) return NO;
    double scale = view.window.backingScaleFactor;
    for (HWND h = NULL; (h = FindWindowExW(NULL, h, TOOLTIPS_CLASSW, NULL)) != NULL;) {
        if (GetWindow(h, GW_OWNER) != w->hwnd || !IsWindowVisible(h)) continue;
        WCHAR buffer[256] = { 0 };
        TTTOOLINFOW tool = { 0 };
        tool.cbSize = TTTOOLINFOW_V2_SIZE;
        tool.hwnd = w->hwnd;
        tool.uId = 1;
        tool.lpszText = buffer;
        SendMessageW(h, TTM_GETTEXTW, 255, (LPARAM)&tool);
        NSMutableString *s = [NSMutableString string];
        for (int i = 0; buffer[i]; i++) [s appendFormat:@"%C", (unichar)buffer[i]];
        *text = s;
        RECT r, inner;
        GetWindowRect(h, &r);
        inner = r;
        SendMessageW(h, TTM_ADJUSTRECT, FALSE, (LPARAM)&inner);
        int ox = 0, oy = 0;
        _cr_win32_view_origin(peer, &ox, &oy);
        POINT origin = { (LONG)(ox * scale + 0.5), (LONG)(oy * scale + 0.5) };
        ClientToScreen(w->hwnd, &origin);
        *left = (inner.left - origin.x) / scale;
        *middle = ((r.top + r.bottom) / 2.0 - origin.y) / scale;
        return YES;
    }
    return NO;
#elif CR_GTK == 3
    GtkWidget *widget = (GtkWidget *)[view _peer], *tip = NULL;
    GList *all = gtk_window_list_toplevels();
    for (GList *l = all; l; l = l->next) {
        if (gtk_style_context_has_class(gtk_widget_get_style_context(l->data), "cr-expansion-tip")) tip = l->data;
    }
    g_list_free(all);
    if (!tip || !gtk_widget_get_mapped(tip)) return NO;
    *text = @(gtk_label_get_text(GTK_LABEL(gtk_bin_get_child(GTK_BIN(tip)))));
    int tx = 0, ty = 0, wx = 0, wy = 0, x = 0, y = 0;
    gdk_window_get_origin(gtk_widget_get_window(tip), &tx, &ty);
    GtkWidget *top = gtk_widget_get_toplevel(widget);
    gdk_window_get_origin(gtk_widget_get_window(top), &wx, &wy);
    gtk_widget_translate_coordinates(widget, top, 0, 0, &x, &y);
    *left = tx + 2 - (wx + x);
    *middle = ty + gtk_widget_get_allocated_height(tip) / 2.0 - (wy + y);
    return YES;
#else
    GtkWidget *widget = (GtkWidget *)[view _peer], *top = GTK_WIDGET(gtk_widget_get_root(widget)), *tip = NULL;
    for (GtkWidget *c = top ? gtk_widget_get_first_child(top) : NULL; c; c = gtk_widget_get_next_sibling(c)) {
        if (gtk_widget_has_css_class(c, "cr-expansion-tip")) tip = c;
    }
    if (!tip || !gtk_widget_get_mapped(tip)) return NO;
    *text = @(gtk_label_get_text(GTK_LABEL(gtk_popover_get_child(GTK_POPOVER(tip)))));
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(tip));
    double sx = 0, sy = 0, px = 0, py = 0;
    gtk_native_get_surface_transform(GTK_NATIVE(top), &sx, &sy);
    graphene_point_t zero = GRAPHENE_POINT_INIT(0, 0), at;
    if (!gtk_widget_compute_point(widget, top, &zero, &at)) return NO;
    px = gdk_popup_get_position_x(GDK_POPUP(surface)) - sx;
    py = gdk_popup_get_position_y(GDK_POPUP(surface)) - sy;
    *left = px + 2 - at.x;
    *middle = py + gdk_surface_get_height(surface) / 2.0 - at.y;
    return YES;
#endif
}

static NSString *tool_tip_text(NSView *view) {
    NSString *text = nil;
    double left, middle;
    return tool_tip(view, &text, &left, &middle) ? text : nil;
}

/* The real pointer over the test window moves there too, as far as the system is concerned, and takes the tool tip away
   again (on Windows each time one shows, on GTK when the window comes late) */
static void park_pointer(void) {
#ifdef _WIN32
    SetCursorPos(GetSystemMetrics(SM_CXSCREEN) - 1, 0);
#else
    _cr_gtk_test_park_pointer();
#endif
}

static NSWindow *window_with(NSTextField *label, NSRect frame) {
    [NSApplication sharedApplication];
    park_pointer();
    _CRExpansionToolTipDelay = 0.03;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 120)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 120)];
    label.frame = frame;
    [window.contentView addSubview:label];
    [window makeKeyAndOrderFront:nil];
    wait_ms(100);
    return window;
}

static void point_at(NSWindow *window, CGFloat x, CGFloat y) {
    _CRViewMouseMoved(window.contentView, NSMakePoint(x, y));
    wait_ms(150);
}

static NSTextField *long_label(void) {
    NSTextField *label = [NSTextField labelWithString:kLong];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.allowsExpansionToolTips = YES;
    return label;
}

static void test_expansiontip_shows_the_text_over_the_label(void) {
    NSTextField *label = long_label();
    NSWindow *window = window_with(label, NSMakeRect(40, 50, 90, 24));
    ASSERT_TRUE(tool_tip_text(label) == nil);
    point_at(window, 60, 60);
    NSString *text = nil;
    double left = -1000, middle = -1000;
    BOOL shown = tool_tip(label, &text, &left, &middle);
    BOOL isField = _CRExpansionToolTipField() == label;
    point_at(window, 300, 60);
    BOOL gone = tool_tip_text(label) == nil;
    [window close];
    ASSERT_TRUE(shown);
    ASSERT_TRUE(isField);
    ASSERT_TRUE([text isEqualToString:kLong]);
    if (fabs(left - 2) > 1.5 || fabs(middle - 12) > 1.5) printf("  left %g, middle %g\n", left, middle);
    ASSERT_TRUE(fabs(left - 2) <= 1.5);
    ASSERT_TRUE(fabs(middle - 12) <= 1.5);
    ASSERT_TRUE(gone);
}

static void test_expansiontip_only_for_a_text_which_is_cut_off(void) {
    NSTextField *label = long_label();
    label.stringValue = @"Short";
    NSWindow *window = window_with(label, NSMakeRect(40, 50, 90, 24));
    point_at(window, 60, 60);
    BOOL fits = tool_tip_text(label) == nil;
    /* exactly as wide as it wants to be: nothing is cut off */
    [label setFrameSize:NSMakeSize(label.intrinsicContentSize.width, 24)];
    point_at(window, 45, 60);
    BOOL fitsExactly = tool_tip_text(label) == nil;
    [label setFrameSize:NSMakeSize(18, 24)];
    point_at(window, 46, 60);
    BOOL cut = [tool_tip_text(label) isEqualToString:@"Short"];
    label.allowsExpansionToolTips = NO;
    point_at(window, 47, 60);
    BOOL notAllowed = tool_tip_text(label) == nil;
    [window close];
    ASSERT_TRUE(fits);
    ASSERT_TRUE(fitsExactly);
    ASSERT_TRUE(cut);
    ASSERT_TRUE(notAllowed);
}

static void test_expansiontip_goes_with_what_it_is_for(void) {
    NSTextField *label = long_label();
    NSWindow *window = window_with(label, NSMakeRect(40, 50, 90, 24));
    NSView *content = window.contentView;
    point_at(window, 60, 60);
    BOOL first = tool_tip_text(label) != nil;
    _CRViewMouseDown(content, CRButtonPrimary, 1, 0, NSMakePoint(60, 60));
    BOOL pressed = tool_tip_text(label) == nil;
    _CRViewMouseUp(content, CRButtonPrimary, 1, 0, NSMakePoint(60, 60));
    point_at(window, 61, 60);
    BOOL staysAway = tool_tip_text(label) == nil;
    point_at(window, 300, 60);
    point_at(window, 60, 60);
    BOOL again = tool_tip_text(label) != nil;
    label.stringValue = @"Another text which is too long for it";
    wait_ms(400);
    BOOL otherText = tool_tip_text(label) == nil;
    point_at(window, 61, 60);
    BOOL ofOtherText = [tool_tip_text(label) hasPrefix:@"Another"];
    label.hidden = YES;
    wait_ms(400);
    BOOL hidden = tool_tip_text(label) == nil;
    label.hidden = NO;
    point_at(window, 62, 60);
    BOOL shownAgain = tool_tip_text(label) != nil;
    _CRWindowPointerLeft(window);
    BOOL left = tool_tip_text(label) == nil;
    point_at(window, 60, 60);
    [window close];
    wait_ms(400);
    BOOL closed = _CRExpansionToolTipField() == nil;
    ASSERT_TRUE(first);
    ASSERT_TRUE(pressed);
    ASSERT_TRUE(staysAway);
    ASSERT_TRUE(again);
    ASSERT_TRUE(otherText);
    ASSERT_TRUE(ofOtherText);
    ASSERT_TRUE(hidden);
    ASSERT_TRUE(shownAgain);
    ASSERT_TRUE(left);
    ASSERT_TRUE(closed);
}

/* A label which draws nothing and lets clicks through: laid over a text which a view draws itself, it gives that the tool
   tip */
@interface CRInvisibleLabel : NSTextField
@end

@implementation CRInvisibleLabel
- (void)drawRect:(NSRect)dirtyRect { (void)dirtyRect; }
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
@end

static int ink_of(NSView *view) {
    [view setNeedsDisplay:YES];
    wait_ms(50);
    CRRender r = render_view(view);
    int ink = 0;
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            if (render_pixel(r, x, y) != render_pixel(r, 0, 0)) ink++;
        }
    }
    render_free(r);
    return ink;
}

static void test_expansiontip_of_a_label_which_draws_itself(void) {
    CRInvisibleLabel *label = [CRInvisibleLabel labelWithString:@""];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.allowsExpansionToolTips = YES;
    NSWindow *window = window_with(label, NSMakeRect(40, 50, 90, 24));
    label.stringValue = @"plain";
    BOOL plain = [label.stringValue isEqualToString:@"plain"];
    label.attributedStringValue = [[NSAttributedString alloc] initWithString:kLong attributes:@{
        NSFontAttributeName : [NSFont systemFontOfSize:12],
        NSForegroundColorAttributeName : NSColor.redColor
    }];
    BOOL attributed = [label.stringValue isEqualToString:kLong];
    int ink = ink_of(window.contentView);
    point_at(window, 60, 60);
    NSString *text = nil;
    double left = -1000, middle = -1000;
    BOOL shown = tool_tip(label, &text, &left, &middle);
    [window close];
    NSTextField *usual = long_label();
    window = window_with(usual, NSMakeRect(40, 50, 90, 24));
    int usualInk = ink_of(window.contentView);
    [window close];
    ASSERT_TRUE(plain);
    ASSERT_TRUE(attributed);
    ASSERT_EQ(ink, 0);
    ASSERT_TRUE(usualInk > 0);
    ASSERT_TRUE(shown);
    ASSERT_TRUE([text isEqualToString:kLong]);
    ASSERT_TRUE(fabs(left - 2) <= 1.5);
    ASSERT_TRUE(fabs(middle - 12) <= 1.5);
}

#if !defined(_WIN32) && CR_GTK == 3
/* With the pointer of the system: the tool tip comes up under it, and must not be taken for the end of the label (it
   closed at once, and opened again, for ever) */
static void test_expansiontip_stays_under_the_real_pointer(void) {
    NSTextField *label = long_label();
    NSWindow *window = window_with(label, NSMakeRect(40, 50, 90, 24));
    GtkWidget *widget = (GtkWidget *)[label _peer], *top = gtk_widget_get_toplevel(widget);
    GdkDevice *pointer = gdk_seat_get_pointer(gdk_display_get_default_seat(gtk_widget_get_display(top)));
    int ox = 0, oy = 0, x = 0, y = 0;
    gdk_window_get_origin(gtk_widget_get_window(top), &ox, &oy);
    gtk_widget_translate_coordinates(widget, top, 20, 12, &x, &y);
    gdk_device_warp(pointer, gtk_widget_get_screen(top), ox + x - 2, oy + y);
    wait_ms(50);
    gdk_device_warp(pointer, gtk_widget_get_screen(top), ox + x, oy + y);
    int shown = 0;
    wait_ms(300);
    for (int i = 0; i < 40; i++) {
        wait_ms(10);
        if (tool_tip_text(label)) shown++;
    }
    gdk_device_warp(pointer, gtk_widget_get_screen(top), ox + x + 200, oy + y);
    wait_ms(200);
    BOOL gone = tool_tip_text(label) == nil;
    [window close];
    ASSERT_EQ(shown, 40);
    ASSERT_TRUE(gone);
}
#endif

void run_expansiontip_tests(void) {
    printf("\n=== expansiontip ===\n");
    NSTimeInterval delay = _CRExpansionToolTipDelay;
    RUN_TEST(test_expansiontip_shows_the_text_over_the_label);
    RUN_TEST(test_expansiontip_only_for_a_text_which_is_cut_off);
    RUN_TEST(test_expansiontip_goes_with_what_it_is_for);
    RUN_TEST(test_expansiontip_of_a_label_which_draws_itself);
#if !defined(_WIN32) && CR_GTK == 3
    RUN_TEST(test_expansiontip_stays_under_the_real_pointer);
#endif
    _CRExpansionToolTipDelay = delay;
}
