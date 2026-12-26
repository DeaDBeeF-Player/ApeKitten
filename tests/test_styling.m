/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Styling: the application style sheet, the dark and light appearance (NSApp.appearance), the accent colours, the
 * colours of table rows and the height of a text field with a font of its own, on both backends. The assertions read
 * widget sizes, the classes the widgets have and the pixels of a rendered table, not the look of a whole window.
 * Suite "styling" (--suite=styling).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "render_view.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#include "comma_locale.h"
#include <glib/gstdio.h>
#include <math.h>

extern BOOL _CRAccentColorNamed(const char *name, double *r, double *g, double *b);
extern BOOL _CRThemeIsDark(void);

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

/* Pumps until the condition holds, for at most two seconds (a new theme variant is loaded a moment after the setting) */
static void pump_until(BOOL (^done)(void)) {
    for (int i = 0; i < 2000 && !done(); i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

static int natural_height(GtkWidget *w) {
    int h = 0;
    _cr_gtk_measure(w, GTK_ORIENTATION_VERTICAL, -1, NULL, &h);
    return h;
}

static double luminance(NSColor *c) {
    CGFloat r, g, b, a;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return 0.299 * r + 0.587 * g + 0.114 * b;
}

/* The theme the tests run in is GTK's own Adwaita, which has a dark variant: the machine's setting may name a theme
   that is not installed (the Docker image says Yaru), and GTK 3 then has no dark variant to switch to */
static void use_builtin_theme(void) {
    GtkSettings *s = gtk_settings_get_default();
    gchar *name = NULL;
    g_object_get(s, "gtk-theme-name", &name, NULL);
    if (!name || strcmp(name, "Adwaita") != 0) g_object_set(s, "gtk-theme-name", "Adwaita", NULL);
    g_free(name);
}

static NSWindow *show_window(NSView *content, CGFloat w, CGFloat h) {
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.contentView = content;
    [win makeKeyAndOrderFront:nil];
    use_builtin_theme();
    pump(60);
    return win;
}

/* --- the style sheet --- */

/* GTK only prints a warning for a style rule it cannot read (the node names and the properties differ between GTK 3
   and GTK 4), so the library counts them */
static void test_style_sheets_have_no_parse_errors(void) {
    [NSApplication sharedApplication];
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:nil];
    NSWindow *win = show_window(button, 200, 80);
    ASSERT_TRUE(win != nil);
    ASSERT_EQ(_cr_css_error_count, 0);
    [win close];
}

/* the sizes of the default style: AppKit's regular controls are about 24 points tall, not the theme's 34 */
static void test_default_style_makes_controls_the_size_of_appkits(void) {
    [NSApplication sharedApplication];
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:nil];
    NSTextField *field = [NSTextField textFieldWithString:@"Text"];
    NSStackView *stack = [NSStackView stackViewWithViews:@[ button, field ]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    NSWindow *win = show_window(stack, 200, 120);
    ASSERT_TRUE(win != nil);
    ASSERT_TRUE(natural_height([button _gtkWidget]) >= 18 && natural_height([button _gtkWidget]) <= 28);
    ASSERT_TRUE(natural_height([field _gtkWidget]) >= 18 && natural_height([field _gtkWidget]) <= 28);
    [win close];
}

/* --- the height of a text field follows its font (the preferred height of a GTK 3 entry looked as if it did not) --- */

static void test_text_field_height_follows_its_font(void) {
    [NSApplication sharedApplication];
    NSTextField *plain = [NSTextField textFieldWithString:@"Wxyz"];
    NSTextField *big = [NSTextField textFieldWithString:@"Wxyz"];
    NSTextField *late = [NSTextField textFieldWithString:@"Wxyz"];
    big.font = [NSFont systemFontOfSize:30.0];
    NSStackView *stack = [NSStackView stackViewWithViews:@[ plain, big, late ]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    NSWindow *window = show_window(stack, 300, 300);
    int hPlain = natural_height([plain _gtkWidget]);
    int hBig = natural_height([big _gtkWidget]);
    /* the text of the big field is taller than the plain field: the field is at least as tall as its text */
    PangoLayout *layout = gtk_widget_create_pango_layout(_cr_gtk_editable_text_widget([big _gtkWidget]), "Wxyz");
    int textHeight = 0;
    pango_layout_get_pixel_size(layout, NULL, &textHeight);
    g_object_unref(layout);
    ASSERT_TRUE(textHeight >= 30);
    ASSERT_TRUE(hPlain >= 18 && hPlain <= 30);
    ASSERT_TRUE(hBig >= textHeight);
    ASSERT_TRUE(hBig > hPlain + 5);
    ASSERT_DOUBLE_EQ(natural_height([late _gtkWidget]), hPlain, 0.5);
    late.font = [NSFont systemFontOfSize:30.0];
    /* GTK 3 animates the change of a font size over a fraction of a second (a CSS transition), so wait for the end */
    pump_until(^BOOL { return natural_height([late _gtkWidget]) >= hBig; });
    ASSERT_DOUBLE_EQ(natural_height([late _gtkWidget]), hBig, 1.0);
    late.font = nil;
    pump_until(^BOOL { return natural_height([late _gtkWidget]) <= hPlain; });
    ASSERT_DOUBLE_EQ(natural_height([late _gtkWidget]), hPlain, 0.5);
    [window close];
}

/* --- a colour which a CSS transition would fade --- */

/* GTK 3 fades the colours of a widget over ~200 ms after a change of its state (the focus, the checked and the
   insensitive state, the selected tab...). A reading of a colour right after such a change (a pixel test, and the
   user's eye, AppKit changes at once) must see the end colour: the widget is drawn right after the change and again
   when a fade would be over, and the two must be the same. Returns the number of pixels which differ. The caller has
   let the window settle; it is settled again when this returns, for the next change. */
#define FADE_MS 500 /* more than twice as long as the longest one */

static int pixels_changing_after(NSView *view, void (^change)(void)) {
    change();
    pump(25);
    CRRender early = render_view(view);
    pump(FADE_MS);
    CRRender late = render_view(view);
    int count = 0;
    if (early.width != late.width || early.height != late.height) count = -1;
    else {
        for (int y = 0; y < late.height; y++) {
            for (int x = 0; x < late.width; x++) {
                if (render_colour_distance(render_pixel(early, x, y), render_pixel(late, x, y)) > 9) count++;
            }
        }
    }
    render_free(early);
    render_free(late);
    return count;
}

static void test_state_changes_of_controls_show_their_final_colours_at_once(void) {
    render_prepare_colours();
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:nil];
    NSButton *check = [NSButton checkboxWithTitle:@"Check" target:nil action:nil];
    NSButton *radio = [NSButton radioButtonWithTitle:@"Radio" target:nil action:nil];
    NSSlider *slider = [NSSlider sliderWithValue:0.5 minValue:0 maxValue:1 target:nil action:nil];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 24) pullsDown:NO];
    [popup addItemsWithTitles:@[ @"One", @"Two" ]];
    NSSegmentedControl *segments = [NSSegmentedControl segmentedControlWithLabels:@[ @"A", @"B", @"C" ]
                                                                     trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                           target:nil action:nil];
    NSTextField *field = [NSTextField textFieldWithString:@"Text"];
    NSTextField *other = [NSTextField textFieldWithString:@"Other"];
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 200, 80)];
    for (int i = 0; i < 2; i++) {
        NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:@(i)];
        item.label = i ? @"Second" : @"First";
        item.view = [[NSView alloc] initWithFrame:NSZeroRect];
        [tabs addTabViewItem:item];
    }
    NSStackView *stack = [NSStackView stackViewWithViews:@[ button, check, radio, slider, popup, segments, field, other, tabs ]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    NSWindow *window = show_window(stack, 260, 420);
    render_make_key(window);
    [window makeFirstResponder:other];
    pump(FADE_MS);

    int unstable = 0;
#define CHECK_FINAL(view, change) do { \
        int n = pixels_changing_after(view, ^{ change; }); \
        if (n != 0) { printf("  [fading] %s after %s: %d pixels\n", #view, #change, n); unstable++; } \
    } while (0)
    CHECK_FINAL(button, button.enabled = NO);
    CHECK_FINAL(button, button.enabled = YES);
    CHECK_FINAL(check, check.state = NSControlStateValueOn);
    CHECK_FINAL(radio, radio.state = NSControlStateValueOn);
    CHECK_FINAL(slider, slider.enabled = NO);
    CHECK_FINAL(popup, popup.enabled = NO);
    CHECK_FINAL(segments, segments.selectedSegment = 1);
    CHECK_FINAL(field, [window makeFirstResponder:field]);
    CHECK_FINAL(field, [window makeFirstResponder:other]);
    CHECK_FINAL(tabs, [tabs selectTabViewItemAtIndex:1]);
#undef CHECK_FINAL
    ASSERT_EQ(unstable, 0);
    [window close];
}

/* --- the accent colour --- */

static void test_accent_colour_names(void) {
    double r = 0, g = 0, b = 0;
    ASSERT_TRUE(_CRAccentColorNamed("blue", &r, &g, &b));
    ASSERT_DOUBLE_EQ(r, 0x35 / 255.0, 0.001);
    ASSERT_DOUBLE_EQ(g, 0x84 / 255.0, 0.001);
    ASSERT_DOUBLE_EQ(b, 0xe4 / 255.0, 0.001);
    const char *names[] = { "teal", "green", "yellow", "orange", "red", "pink", "purple", "slate" };
    for (int i = 0; i < 8; i++) {
        ASSERT_TRUE(_CRAccentColorNamed(names[i], &r, &g, &b));
        ASSERT_TRUE(r >= 0 && r <= 1 && g >= 0 && g <= 1 && b >= 0 && b <= 1);
    }
    ASSERT_TRUE(!_CRAccentColorNamed("chartreuse", &r, &g, &b));
    ASSERT_TRUE(!_CRAccentColorNamed(NULL, &r, &g, &b));
}

static void test_accent_colour_is_the_selection_colour_of_the_theme(void) {
    [NSApplication sharedApplication];
    [show_window([NSView new], 100, 100) close]; /* GTK is up */
    NSColor *accent = NSColor.controlAccentColor;
    CGFloat r, g, b, a;
    [accent getRed:&r green:&g blue:&b alpha:&a];
    ASSERT_DOUBLE_EQ(a, 1.0, 0.001);
    /* a colour, not the grey of a missing lookup: the theme's accent is saturated */
    ASSERT_TRUE(MAX(r, MAX(g, b)) - MIN(r, MIN(g, b)) > 0.2);
    ASSERT_TRUE([accent isEqual:NSColor.selectedContentBackgroundColor] ||
                luminance(accent) == luminance(NSColor.selectedContentBackgroundColor));
    /* the text on it is light */
    ASSERT_TRUE(luminance(NSColor.alternateSelectedControlTextColor) > 0.8);
}

/* --- dark and light --- */

static void test_system_colours_have_a_light_and_a_dark_value(void) {
    [NSApplication sharedApplication];
    [show_window([NSView new], 100, 100) close];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    double lightRed = luminance(NSColor.systemRedColor);
    double lightBlue = luminance(NSColor.systemBlueColor);
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    ASSERT_TRUE(luminance(NSColor.systemRedColor) != lightRed);
    ASSERT_TRUE(luminance(NSColor.systemBlueColor) != lightBlue);
    NSApp.appearance = nil;
    /* named colours are colours */
    NSArray<NSColor *> *named = @[ NSColor.systemRedColor, NSColor.systemOrangeColor, NSColor.systemYellowColor,
                                   NSColor.systemGreenColor, NSColor.systemTealColor, NSColor.systemBlueColor,
                                   NSColor.systemIndigoColor, NSColor.systemPurpleColor, NSColor.systemPinkColor,
                                   NSColor.systemBrownColor, NSColor.systemMintColor, NSColor.systemCyanColor ];
    for (NSColor *c in named) ASSERT_TRUE(c != nil);
}

static void test_appearance_names(void) {
    NSAppearance *aqua = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSAppearance *dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    ASSERT_TRUE(![aqua isEqual:dark]);
    ASSERT_TRUE([[dark name] isEqualToString:NSAppearanceNameDarkAqua]);
    NSArray *both = @[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ];
    ASSERT_TRUE([[aqua bestMatchFromAppearancesWithNames:both] isEqualToString:NSAppearanceNameAqua]);
    ASSERT_TRUE([[dark bestMatchFromAppearancesWithNames:both] isEqualToString:NSAppearanceNameDarkAqua]);
    NSArray *withVibrant = @[ NSAppearanceNameAqua, NSAppearanceNameVibrantDark ];
    ASSERT_TRUE([[dark bestMatchFromAppearancesWithNames:withVibrant] isEqualToString:NSAppearanceNameVibrantDark]);
    ASSERT_TRUE([dark bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua ]] == nil);
}

/* NSApp.appearance pins the theme variant: effectiveAppearance, the semantic colours, the class "cr-dark" of the
   windows and the GTK setting all follow, and nil gives control back to the system */
static void test_app_appearance_switches_dark_and_light(void) {
    [NSApplication sharedApplication];
    NSWindow *win = show_window([NSView new], 200, 100);
    GtkWidget *gw = [win _gtkWindowWidget];
    ASSERT_TRUE(NSApp.appearance == nil);

    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    ASSERT_TRUE([NSApp.appearance isEqual:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]]);
    ASSERT_TRUE([NSApp.effectiveAppearance isEqual:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]]);
    ASSERT_TRUE(_cr_gtk_has_class(gw, "cr-dark"));
    gboolean preferDark = FALSE;
    g_object_get(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", &preferDark, NULL);
    ASSERT_TRUE(preferDark);
    /* the theme itself (window and text colours) follows once GTK has loaded the dark variant */
    pump_until(^BOOL { return luminance(NSColor.windowBackgroundColor) < 0.5; });
    ASSERT_TRUE(luminance(NSColor.windowBackgroundColor) < 0.5);
    ASSERT_TRUE(luminance(NSColor.textBackgroundColor) < 0.5);
    ASSERT_TRUE(luminance(NSColor.labelColor) > 0.5);

    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    ASSERT_TRUE([NSApp.effectiveAppearance isEqual:[NSAppearance appearanceNamed:NSAppearanceNameAqua]]);
    ASSERT_TRUE(!_cr_gtk_has_class(gw, "cr-dark"));
    g_object_get(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", &preferDark, NULL);
    ASSERT_TRUE(!preferDark);
    pump_until(^BOOL { return luminance(NSColor.windowBackgroundColor) > 0.5; });
    ASSERT_TRUE(luminance(NSColor.windowBackgroundColor) > 0.5);
    ASSERT_TRUE(luminance(NSColor.labelColor) < 0.5);

    /* the system's again: what the program had before (the environment of the tests is a light one) */
    NSApp.appearance = nil;
    ASSERT_TRUE(NSApp.appearance == nil);
    pump_until(^BOOL { return luminance(NSColor.windowBackgroundColor) > 0.5; });
    ASSERT_TRUE(luminance(NSColor.windowBackgroundColor) > 0.5);
    ASSERT_TRUE(!_cr_gtk_has_class(gw, "cr-dark"));
    [win close];
}

static GdkRGBA text_colour_at(GtkTextBuffer *buffer, int offset) {
    GtkTextIter at;
    gtk_text_buffer_get_iter_at_offset(buffer, &at, offset);
    GSList *tags = gtk_text_iter_get_tags(&at); /* in the order of their priority: the last one with a colour counts */
    GdkRGBA colour = { 0, 0, 1, 0 };
    for (GSList *l = tags; l; l = l->next) {
        gboolean set = FALSE;
        g_object_get(l->data, "foreground-set", &set, NULL);
        if (!set) continue;
        GdkRGBA *found = NULL;
        g_object_get(l->data, "foreground-rgba", &found, NULL);
        if (found) colour = *found;
        gdk_rgba_free(found);
    }
    g_slist_free(tags);
    return colour;
}

/* A text view which is shown: its background, the text and what was appended with a semantic colour take the values of
   the new theme, what was appended in red stays red */
static void test_text_view_follows_the_appearance(void) {
    [NSApplication sharedApplication];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    text.textColor = NSColor.textColor;
    text.backgroundColor = NSColor.textBackgroundColor;
    text.string = @"abcd";
    NSDictionary *red = @{ NSForegroundColorAttributeName : [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1] };
    NSDictionary *usual = @{ NSForegroundColorAttributeName : NSColor.controlTextColor };
    [text.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:@"efgh" attributes:red]];
    [text.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:@"ijkl" attributes:usual]];
    NSWindow *win = show_window(text, 200, 100);
    pump_until(^BOOL { return luminance(NSColor.textBackgroundColor) > 0.5; });
    GtkTextBuffer *buffer = gtk_text_view_get_buffer(GTK_TEXT_VIEW([text _gtkWidget]));
    CRRender light = render_view(text);
    unsigned lightCorner = render_pixel(light, 190, 90);
    render_free(light);
    GdkRGBA lightTail = text_colour_at(buffer, 9);

    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    pump_until(^BOOL { return luminance(NSColor.textBackgroundColor) < 0.5; });
    pump(50);
    CRRender dark = render_view(text);
    unsigned darkCorner = render_pixel(dark, 190, 90);
    double brightest = 0; /* of "abc", which has the colour of the view */
    for (int y = 4; y < 24; y++) {
        for (int x = 6; x < 26; x++) brightest = fmax(brightest, render_luminance(render_pixel(dark, x, y)));
    }
    render_free(dark);
    GdkRGBA darkTail = text_colour_at(buffer, 9), darkRed = text_colour_at(buffer, 5);

    NSApp.appearance = nil;
    pump_until(^BOOL { return luminance(NSColor.textBackgroundColor) > 0.5; });
    [win close];

    ASSERT_TRUE(render_luminance(lightCorner) > render_luminance(darkCorner) * 2);
    ASSERT_TRUE(lightTail.red < 0.5);
    ASSERT_TRUE(darkTail.red > 0.5 && darkTail.green > 0.5);
    ASSERT_TRUE(brightest > 0.6);
    ASSERT_DOUBLE_EQ(darkRed.red, 1, 0.01);
    ASSERT_DOUBLE_EQ(darkRed.green, 0, 0.01);
}

/* The colour GTK draws the text of the widget in (of an entry, its text) */
static void widget_text_rgba(GtkWidget *w, double rgba[4]) {
    if (GTK_IS_EDITABLE(w)) w = _cr_gtk_editable_text_widget(w);
    GdkRGBA c = { 0, 0, 0, 0 };
#if CR_GTK == 4
    gtk_widget_get_color(w, &c);
#else
    GtkStyleContext *sc = gtk_widget_get_style_context(w);
    gtk_style_context_get_color(sc, gtk_style_context_get_state(sc), &c);
#endif
    rgba[0] = c.red, rgba[1] = c.green, rgba[2] = c.blue, rgba[3] = c.alpha;
}

/* The size of the widget's font in pixels */
static double widget_font_size(GtkWidget *w) {
    const PangoFontDescription *desc = pango_context_get_font_description(gtk_widget_get_pango_context(w));
    double size = (double)pango_font_description_get_size(desc) / PANGO_SCALE;
    return pango_font_description_get_size_is_absolute(desc) ? size : size * 96.0 / 72;
}

/* CSS has a decimal point, whatever locale the program has set: fonts and colours of controls and text views are those
   which the program gave them */
static void test_fonts_and_colours_in_a_locale_with_a_decimal_comma(void) {
    [NSApplication sharedApplication];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 160)];
    NSTextField *label = [NSTextField labelWithString:@"label"];
    NSTextField *field = [NSTextField textFieldWithString:@"field"];
    NSButton *button = [NSButton buttonWithTitle:@"button" target:nil action:nil];
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(10, 10, 100, 40)];
    label.frame = NSMakeRect(10, 130, 100, 24);
    field.frame = NSMakeRect(10, 100, 100, 26);
    button.frame = NSMakeRect(10, 60, 100, 26);
    for (NSView *v in @[ label, field, button, text ]) [content addSubview:v];
    NSWindow *win = show_window(content, 300, 160);

    char before[128];
    if (!cr_test_set_comma_locale(before)) {
        [win close];
        SKIP_TEST(CR_TEST_NO_COMMA_LOCALE);
    }
    int errors = _cr_css_error_count;
    NSFont *font = [NSFont systemFontOfSize:17.5];
    NSColor *color = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:0.375];
    label.font = field.font = button.font = text.font = font;
    label.textColor = field.textColor = text.textColor = color;
    text.backgroundColor = [NSColor colorWithSRGBRed:0 green:0 blue:1 alpha:0.625];
    /* (GTK 3 lets a change of the font run for a moment) */
    pump_until(^BOOL {
        return fabs(widget_font_size([label _gtkWidget]) - 17.5) < 0.01 && fabs(widget_font_size([field _gtkWidget]) - 17.5) < 0.01 &&
               fabs(widget_font_size([button _gtkWidget]) - 17.5) < 0.01 && fabs(widget_font_size([text _gtkWidget]) - 17.5) < 0.01;
    });
    pump(20);
    errors = _cr_css_error_count - errors;
    double sizes[4] = { widget_font_size([label _gtkWidget]), widget_font_size([field _gtkWidget]),
                        widget_font_size([button _gtkWidget]), widget_font_size([text _gtkWidget]) };
    double labelColor[4], fieldColor[4];
    widget_text_rgba([label _gtkWidget], labelColor);
    widget_text_rgba([field _gtkWidget], fieldColor);
    BOOL kept = cr_test_c_library_writes_a_comma();
    setlocale(LC_NUMERIC, before);
    [win close];

    ASSERT_EQ(errors, 0);
    for (int i = 0; i < 4; i++) ASSERT_DOUBLE_EQ(sizes[i], 17.5, 0.01);
    ASSERT_DOUBLE_EQ(labelColor[0], 1, 0.01);
    ASSERT_DOUBLE_EQ(labelColor[3], 0.375, 0.01);
    ASSERT_DOUBLE_EQ(fieldColor[0], 1, 0.01);
    ASSERT_DOUBLE_EQ(fieldColor[3], 0.375, 0.01);
    ASSERT_TRUE(kept); /* the locale of the program is as it was */
}

/* The text colour of a label and of a field is the colour of the text of its widget; the default colours leave the
   theme's; a disabled one is faded; a semantic colour follows the appearance */
static void test_text_colour_of_labels_and_fields(void) {
    [NSApplication sharedApplication];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 120)];
    NSTextField *label = [NSTextField labelWithString:@"label"];
    NSTextField *field = [NSTextField textFieldWithString:@"field"];
    NSTextField *plain = [NSTextField labelWithString:@"plain"];
    NSTextField *grey = [NSTextField labelWithString:@"secondary"];
    label.frame = NSMakeRect(10, 90, 100, 20);
    field.frame = NSMakeRect(10, 60, 100, 24);
    plain.frame = NSMakeRect(10, 30, 100, 20);
    grey.frame = NSMakeRect(150, 30, 100, 20);
    for (NSView *v in @[ label, field, plain, grey ]) [content addSubview:v];
    NSWindow *win = show_window(content, 300, 120);
    double before[4], theme[4], rgba[4];
    widget_text_rgba([label _gtkWidget], before);
    label.textColor = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
    field.textColor = [NSColor colorWithSRGBRed:0 green:0 blue:1 alpha:1];
    pump(20);
    widget_text_rgba([label _gtkWidget], rgba);
    ASSERT_DOUBLE_EQ(rgba[0], 1, 0.01);
    ASSERT_DOUBLE_EQ(rgba[1], 0, 0.01);
    ASSERT_DOUBLE_EQ(rgba[2], 0, 0.01);
    widget_text_rgba([field _gtkWidget], rgba);
    ASSERT_DOUBLE_EQ(rgba[0], 0, 0.01);
    ASSERT_DOUBLE_EQ(rgba[2], 1, 0.01);
    /* disabled: faded */
    label.enabled = NO;
    pump(20);
    widget_text_rgba([label _gtkWidget], rgba);
    ASSERT_DOUBLE_EQ(rgba[0], 1, 0.01);
    ASSERT_DOUBLE_EQ(rgba[3], 0.5, 0.01);
    label.enabled = YES;
    /* the default colour again: the theme's, as before */
    label.textColor = NSColor.labelColor;
    pump(20);
    widget_text_rgba([label _gtkWidget], rgba);
    widget_text_rgba([plain _gtkWidget], theme);
    for (int i = 0; i < 4; i++) {
        ASSERT_DOUBLE_EQ(rgba[i], before[i], 0.01);
        ASSERT_DOUBLE_EQ(theme[i], before[i], 0.01);
    }
    /* a semantic colour: its value, in the light and then the dark appearance */
    grey.textColor = NSColor.secondaryLabelColor;
    pump(20);
    CGFloat r, g, b, a;
    [NSColor.secondaryLabelColor getRed:&r green:&g blue:&b alpha:&a];
    widget_text_rgba([grey _gtkWidget], rgba);
    ASSERT_DOUBLE_EQ(rgba[0], r, 0.01);
    ASSERT_DOUBLE_EQ(rgba[1], g, 0.01);
    ASSERT_DOUBLE_EQ(rgba[2], b, 0.01);
    double light = 0.299 * rgba[0] + 0.587 * rgba[1] + 0.114 * rgba[2];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    pump_until(^BOOL { return luminance(NSColor.windowBackgroundColor) < 0.5; });
    pump(150); /* (the theme is applied a moment after GTK loaded it) */
    widget_text_rgba([grey _gtkWidget], rgba);
    double dark = 0.299 * rgba[0] + 0.587 * rgba[1] + 0.114 * rgba[2];
    NSApp.appearance = nil;
    pump_until(^BOOL { return luminance(NSColor.windowBackgroundColor) > 0.5; });
    ASSERT_TRUE(light < 0.5 && dark > light);
    [win close];
}

/* --- the size of a font which the program did not set: 13 points as in AppKit, not that of the desktop --- */

/* A table whose cells are text fields made with a frame, without a font, set up again each time they are used */
@interface FontCellTable : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation FontCellTable {
@public
    NSInteger _made, _rows;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return _rows;
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    (void)row;
    NSTableCellView *cell = [tableView makeViewWithIdentifier:tableColumn.identifier owner:self];
    if (!cell) {
        _made++;
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 200, 17)];
        cell.identifier = tableColumn.identifier;
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 1, 200, 16)];
        field.bordered = NO;
        field.drawsBackground = NO;
        [cell addSubview:field];
        cell.textField = field;
    }
    cell.textField.selectable = NO;
    cell.textField.editable = YES;
    cell.textField.stringValue = @"Equalizer";
    return cell;
}
@end

/* How wide the text is which the view draws (the pixels, not what the widget says its font is) */
static int drawn_text_width(NSView *view) {
    CRRender r = render_view(view);
    int first = -1, last = -1;
    unsigned background = render_pixel(r, r.width - 1, r.height / 2);
    for (int x = 0; x < r.width; x++) {
        for (int y = 0; y < r.height; y++) {
            if (render_colour_distance(render_pixel(r, x, y), background) <= 90) continue;
            if (first < 0) first = x;
            last = x;
        }
    }
    render_free(r);
    return first < 0 ? 0 : last - first + 1;
}

/* The font of the desktop, large enough that nobody takes it for the one of the application; NULL: the former one */
static void set_desktop_font(const char *name) {
    static gchar *former;
    GtkSettings *settings = gtk_settings_get_default();
    if (name) {
        g_object_get(settings, "gtk-font-name", &former, NULL);
        g_object_set(settings, "gtk-font-name", name, NULL);
    } else {
        g_object_set(settings, "gtk-font-name", former, NULL);
        g_clear_pointer(&former, g_free);
    }
}

/* A cell which is used again has the font it had */
static void test_field_of_a_cell_keeps_its_font_when_the_table_is_reloaded(void) {
    [NSApplication sharedApplication];
    set_desktop_font("Sans 24");
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 260, 100)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.width = 240;
    [table addTableColumn:column];
    FontCellTable *source = [FontCellTable new];
    source->_rows = 1;
    table.dataSource = source;
    table.delegate = source;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 280, 120)];
    scroll.documentView = table;
    NSWindow *win = show_window(scroll, 280, 120);
    double sizes[4];
    int widths[4];
    for (int i = 0; i < 4; i++) {
        if (i == 1) [table reloadData];
        if (i == 2) {
            [table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:0] columnIndexes:[NSIndexSet indexSetWithIndex:0]];
        }
        if (i == 3) {
            source->_rows = 0;
            [table reloadData];
            pump(60);
            source->_rows = 1;
            [table reloadData];
        }
        if (i > 0) pump(60);
        NSTextField *field = ((NSTableCellView *)[table viewAtColumn:0 row:0 makeIfNecessary:YES]).textField;
        sizes[i] = widget_font_size([field _gtkWidget]);
        widths[i] = drawn_text_width(field);
        fprintf(stderr, "    font %g, text %d wide\n", sizes[i], widths[i]);
    }
    [win close];
    set_desktop_font(NULL);

    ASSERT_EQ((int)source->_made, 1); /* (else the test shows nothing) */
    for (int i = 0; i < 4; i++) {
        ASSERT_DOUBLE_EQ(sizes[i], 13, 0.01);
        ASSERT_TRUE(widths[i] > 0);
        ASSERT_EQ(widths[i], widths[0]);
    }
}

/* The font of the text a control shows: of its widget, or of the first one in it with a text */
static GtkWidget *text_widget_of(GtkWidget *w) {
    if (GTK_IS_LABEL(w)) return w;
    if (GTK_IS_EDITABLE(w)) return _cr_gtk_editable_text_widget(w);
    GtkWidget *label = _cr_gtk_test_find_type(w, GTK_TYPE_LABEL);
    return label ?: w;
}

/* Controls which are taken out of their window, get another text there, are asked for their size and come back */
static void test_controls_keep_their_font_when_they_leave_the_window_and_return(void) {
    [NSApplication sharedApplication];
    set_desktop_font("Sans 24");
    NSButton *button = [NSButton buttonWithTitle:@"before" target:nil action:nil];
    NSButton *check = [NSButton checkboxWithTitle:@"before" target:nil action:nil];
    NSTextField *large = [NSTextField textFieldWithString:@"before"];
    large.font = [NSFont systemFontOfSize:17];
    NSArray<NSControl *> *controls = @[
        [NSTextField labelWithString:@"before"], [NSTextField textFieldWithString:@"before"],
        [[NSSearchField alloc] initWithFrame:NSZeroRect], [[NSSecureTextField alloc] initWithFrame:NSZeroRect],
        [[NSComboBox alloc] initWithFrame:NSZeroRect], button, check, large
    ];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 380)];
    for (NSUInteger i = 0; i < controls.count; i++) {
        controls[i].frame = NSMakeRect(10, 10 + 40 * (CGFloat)i, 250, 30);
        [content addSubview:controls[i]];
    }
    /* (a text view has contexts of its own for its text: the text is looked at) */
    NSTextView *textView = [[NSTextView alloc] initWithFrame:NSMakeRect(10, 330, 250, 40)];
    textView.string = @"Equalizer";
    [content addSubview:textView];
    NSWindow *win = show_window(content, 300, 380);
    int textWidth = drawn_text_width(textView);
    [textView removeFromSuperview];
    textView.string = @"";
    textView.string = @"Equalizer";
    (void)textView.fittingSize;
    [content addSubview:textView];
    double before[8], after[8];
    for (NSUInteger i = 0; i < controls.count; i++) before[i] = widget_font_size(text_widget_of([controls[i] _gtkWidget]));
    for (NSControl *control in controls) {
        [control removeFromSuperview];
        if ([control isKindOfClass:[NSButton class]]) ((NSButton *)control).title = @"after"; else control.stringValue = @"after";
        (void)control.intrinsicContentSize;
        [content addSubview:control];
    }
    pump(60);
    for (NSUInteger i = 0; i < controls.count; i++) {
        after[i] = widget_font_size(text_widget_of([controls[i] _gtkWidget]));
        fprintf(stderr, "    %s: %g, then %g\n", NSStringFromClass([controls[i] class]).UTF8String, before[i], after[i]);
    }
    int textWidthAfter = drawn_text_width(textView);
    fprintf(stderr, "    NSTextView: text %d wide, then %d\n", textWidth, textWidthAfter);

    /* what a field may do and how it looks says nothing about its font */
    NSTextField *field = (NSTextField *)controls[1];
    double states[4];
    field.editable = NO;
    pump(20);
    states[0] = widget_font_size([field _gtkWidget]);
    field.selectable = NO;
    field.bezeled = NO;
    pump(20);
    states[1] = widget_font_size([field _gtkWidget]);
    field.enabled = NO;
    pump(20);
    states[2] = widget_font_size([field _gtkWidget]);
    field.enabled = field.editable = field.bezeled = YES;
    pump(20);
    states[3] = widget_font_size([field _gtkWidget]);
    [win close];
    set_desktop_font(NULL);

    for (int i = 0; i < 8; i++) {
        ASSERT_DOUBLE_EQ(before[i], i == 7 ? 17 : 13, 0.01);
        ASSERT_DOUBLE_EQ(after[i], i == 7 ? 17 : 13, 0.01);
    }
    for (int i = 0; i < 4; i++) ASSERT_DOUBLE_EQ(states[i], 13, 0.01);
    ASSERT_TRUE(textWidth > 0);
    ASSERT_TRUE(abs(textWidthAfter - textWidth) <= 2); /* (the edges of the letters may fall between other pixels) */
}

/* A field has another font while it is out of the window, and back in it the first one again (the text of a selected
   row of a source list is made bold after the delegate has set up its cell) */
static void test_field_which_gets_its_former_font_back_in_the_window_has_it(void) {
    [NSApplication sharedApplication];
    NSTextField *field = [NSTextField textFieldWithString:@"before"];
    field.font = [NSFont boldSystemFontOfSize:20];
    field.frame = NSMakeRect(10, 10, 250, 30);
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 60)];
    [content addSubview:field];
    NSWindow *win = show_window(content, 300, 60);
    [field removeFromSuperview];
    field.font = [NSFont systemFontOfSize:15];
    field.stringValue = @"after";
    [content addSubview:field];
    field.font = [NSFont boldSystemFontOfSize:20];
    pump(60);
    double size = widget_font_size([field _gtkWidget]);
    PangoContext *context = gtk_widget_get_pango_context(text_widget_of([field _gtkWidget]));
    PangoWeight weight = pango_font_description_get_weight(pango_context_get_font_description(context));
    [win close];
    ASSERT_DOUBLE_EQ(size, 20, 0.01);
    ASSERT_EQ((int)weight, (int)PANGO_WEIGHT_BOLD);
}

/* A program measures its views before it shows them, to make the window as large as they need */
static void test_controls_have_their_size_before_they_are_in_a_window(void) {
    [NSApplication sharedApplication];
    set_desktop_font("Sans 24");
    NSTextField *wrapping = [NSTextField wrappingLabelWithString:@"A label whose text is too long for one line of it"];
    wrapping.preferredMaxLayoutWidth = 150;
    NSTextField *large = [NSTextField labelWithString:@"A label with a font of its own"];
    large.font = [NSFont systemFontOfSize:17];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [popup addItemsWithTitles:@[@"First", @"Second"]];
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 250, 100)];
    NSTabViewItem *tab = [[NSTabViewItem alloc] initWithIdentifier:@"tab"];
    tab.label = @"Tab";
    tab.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    [tabs addTabViewItem:tab];
    NSArray<NSView *> *views = @[
        [NSTextField labelWithString:@"A label"], wrapping, large, [NSTextField textFieldWithString:@"A field"],
        [NSButton buttonWithTitle:@"A button" target:nil action:nil],
        [NSButton checkboxWithTitle:@"A check box" target:nil action:nil], popup, tabs
    ];
    double fonts[8];
    NSSize before[8], after[8];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 500)];
    for (NSUInteger i = 0; i < views.count; i++) {
        /* each fills a view, whose size is asked for */
        NSView *view = views[i];
        NSView *holder = [[NSView alloc] initWithFrame:NSMakeRect(10, 10 + 50 * (CGFloat)i, 250, i == 7 ? 100 : 40)];
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [holder addSubview:view];
        [NSLayoutConstraint activateConstraints:@[
            [view.topAnchor constraintEqualToAnchor:holder.topAnchor],
            [view.bottomAnchor constraintEqualToAnchor:holder.bottomAnchor],
            [view.leadingAnchor constraintEqualToAnchor:holder.leadingAnchor],
            [view.trailingAnchor constraintEqualToAnchor:holder.trailingAnchor],
        ]];
        before[i] = holder.fittingSize;
        fonts[i] = widget_font_size(text_widget_of([view _gtkWidget]));
        [content addSubview:holder];
    }

    NSWindow *win = show_window(content, 300, 500);
    pump(60);
    for (NSUInteger i = 0; i < views.count; i++) {
        after[i] = views[i].superview.fittingSize;
        fprintf(stderr, "    %s: font %g, %g x %g, in the window %g x %g\n", NSStringFromClass([views[i] class]).UTF8String,
                fonts[i], before[i].width, before[i].height, after[i].width, after[i].height);
    }
    [win close];
    set_desktop_font(NULL);

    for (int i = 0; i < 8; i++) {
        ASSERT_DOUBLE_EQ(fonts[i], i == 2 ? 17 : 13, 0.01);
        ASSERT_TRUE(before[i].height > 0);
        ASSERT_DOUBLE_EQ(before[i].height, after[i].height, 0.01);
        /* (GTK 4 makes the list of a popup button, which has its width, only in a window) */
        if (views[i] != popup) ASSERT_DOUBLE_EQ(before[i].width, after[i].width, 0.01);
    }
}

/* a window made while the dark appearance is on has the class from the start */
static void test_window_made_in_dark_appearance_has_the_dark_class(void) {
    [NSApplication sharedApplication];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSWindow *win = show_window([NSView new], 200, 100);
    ASSERT_TRUE(_cr_gtk_has_class([win _gtkWindowWidget], "cr-dark"));
    NSApp.appearance = nil;
    pump_until(^BOOL { return !_cr_gtk_has_class([win _gtkWindowWidget], "cr-dark"); });
    ASSERT_TRUE(!_cr_gtk_has_class([win _gtkWindowWidget], "cr-dark"));
    [win close];
}

/* (the colours of the rows of a table are in test_table_header.m: they run on every backend) */

/* --- the desktop's own preferences (GTK 3 reads them from GSettings, GTK 4 from the portal) --- */

#if CR_GTK == 3
/* Starts a process of its own on a GSettings keyfile which has the given content, and returns what it printed */
int run_styling_scenario(const char *name) {
    alarm(30);
    [NSApplication sharedApplication];
    NSWindow *win = show_window([NSView new], 100, 100);
    if (strcmp(name, "dark-then-aqua") == 0) NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    if (strcmp(name, "dark") == 0) {
        pump_until(^BOOL { return [NSApp.effectiveAppearance.name isEqualToString:NSAppearanceNameDarkAqua]; });
    } else {
        pump(800);
    }
    CGFloat r, g, b, a;
    [NSColor.controlAccentColor getRed:&r green:&g blue:&b alpha:&a];
    printf("appearance=%s accent=%02x%02x%02x\n", [NSApp.effectiveAppearance.name UTF8String], (int)(r * 255.0 + 0.5),
           (int)(g * 255.0 + 0.5), (int)(b * 255.0 + 0.5));
    fflush(stdout);
    [win close];
    return 0;
}

static NSString *run_scenario_with_keyfile(const char *scenario, const char *keyfile) {
    gchar *home = g_dir_make_tmp("apekitten-styling-XXXXXX", NULL);
    if (!home) return @"";
    gchar *dir = g_build_filename(home, "glib-2.0", "settings", NULL);
    g_mkdir_with_parents(dir, 0700);
    gchar *path = g_build_filename(dir, "keyfile", NULL);
    g_file_set_contents(path, keyfile, -1, NULL);
    char scenarioArg[64];
    snprintf(scenarioArg, sizeof scenarioArg, "--styling-scenario=%s", scenario);
    char *argv[] = { "/proc/self/exe", scenarioArg, NULL };
    char **envp = g_environ_setenv(g_get_environ(), "GSETTINGS_BACKEND", "keyfile", TRUE);
    envp = g_environ_setenv(envp, "HOME", home, TRUE);
    envp = g_environ_setenv(envp, "XDG_CONFIG_HOME", home, TRUE);
    gchar *out = NULL;
    gint status = 0;
    GError *error = NULL;
    gboolean ok = g_spawn_sync(NULL, argv, envp, G_SPAWN_CHILD_INHERITS_STDIN, NULL, NULL, &out, NULL, &status, &error);
    g_strfreev(envp);
    NSString *result = @"";
    if (!ok) {
        fprintf(stderr, "  cannot start the child: %s\n", error ? error->message : "?");
        g_clear_error(&error);
    } else if (!g_spawn_check_wait_status(status, NULL)) {
        fprintf(stderr, "  the child failed (status %d)\n", status);
    } else if (out) {
        result = @(out);
    }
    g_free(out);
    g_unlink(path);
    g_rmdir(dir);
    gchar *parent = g_build_filename(home, "glib-2.0", NULL);
    gchar *settings = g_build_filename(home, "glib-2.0", "settings", NULL);
    g_rmdir(settings);
    g_rmdir(parent);
    g_rmdir(home);
    g_free(settings);
    g_free(parent);
    g_free(path);
    g_free(dir);
    g_free(home);
    return result;
}

static void test_desktop_dark_preference_switches_the_appearance(void) {
    NSString *none = run_scenario_with_keyfile("light", "[org/gnome/desktop/interface]\ncolor-scheme='default'\n");
    ASSERT_TRUE([none hasPrefix:@"appearance=NSAppearanceNameAqua "]);
    NSString *dark = run_scenario_with_keyfile("dark", "[org/gnome/desktop/interface]\ncolor-scheme='prefer-dark'\n");
    ASSERT_TRUE([dark hasPrefix:@"appearance=NSAppearanceNameDarkAqua "]);
    /* the program's own choice is stronger than the desktop's */
    NSString *pinned = run_scenario_with_keyfile("dark-then-aqua", "[org/gnome/desktop/interface]\ncolor-scheme='prefer-dark'\n");
    ASSERT_TRUE([pinned hasPrefix:@"appearance=NSAppearanceNameAqua "]);
}

static void test_desktop_accent_colour_is_the_accent_colour(void) {
    NSString *def = run_scenario_with_keyfile("light", "[org/gnome/desktop/interface]\naccent-color='blue'\n");
    ASSERT_TRUE([def hasSuffix:@"accent=3584e4\n"]);
    NSString *orange = run_scenario_with_keyfile("light", "[org/gnome/desktop/interface]\naccent-color='orange'\n");
    ASSERT_TRUE([orange hasSuffix:@"accent=ed5b00\n"]);
    NSString *purple = run_scenario_with_keyfile("light", "[org/gnome/desktop/interface]\naccent-color='purple'\n");
    ASSERT_TRUE([purple hasSuffix:@"accent=9141ac\n"]);
}
#endif

/* --- the icon of the program --- */

/* In a process of its own: whether the icon theme has an icon with the name of the program */
int run_program_icon_scenario(void) {
    alarm(30);
    [NSApplication sharedApplication];
#if CR_GTK == 3
    GtkIconTheme *theme = gtk_icon_theme_get_default();
#else
    GtkIconTheme *theme = gtk_icon_theme_get_for_display(gdk_display_get_default());
#endif
    printf("%s: %s\n", g_get_prgname(), gtk_icon_theme_has_icon(theme, g_get_prgname()) ? "icon" : "no icon");
    return 0;
}

/* Starts a copy of this program as <a new folder>/<program>, with an icon of its name in <the folder>/<icons> (NULL:
   without one), and returns what the scenario printed */
static NSString *run_program_with_icons(NSString *program, NSString *icons) {
    gchar *root = g_dir_make_tmp("apekitten-icon-XXXXXX", NULL);
    if (!root) return @"";
    NSString *path = [@(root) stringByAppendingPathComponent:program];
    NSString *folder = [path stringByDeletingLastPathComponent];
    g_mkdir_with_parents(folder.UTF8String, 0700);
    if (icons) {
        NSString *apps = [[@(root) stringByAppendingPathComponent:icons] stringByAppendingPathComponent:@"hicolor/48x48/apps"];
        g_mkdir_with_parents(apps.UTF8String, 0700);
        NSString *file = [apps stringByAppendingPathComponent:[path.lastPathComponent stringByAppendingString:@".png"]];
        cairo_surface_t *picture = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 48, 48);
        cairo_surface_write_to_png(picture, file.UTF8String);
        cairo_surface_destroy(picture);
    }
    NSString *result = @"";
    GError *error = NULL;
    GFile *from = g_file_new_for_path("/proc/self/exe"), *to = g_file_new_for_path(path.UTF8String);
    char *argv[] = { (char *)path.UTF8String, "--program-icon-scenario", NULL };
    gchar *out = NULL;
    gint status = 0;
    if (!g_file_copy(from, to, G_FILE_COPY_NONE, NULL, NULL, NULL, &error) || g_chmod(path.UTF8String, 0700) != 0 ||
        !g_spawn_sync(NULL, argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, &out, NULL, &status, &error)) {
        fprintf(stderr, "  cannot start the copy: %s\n", error ? error->message : "?");
        g_clear_error(&error);
    } else if (out) {
        result = @(out);
    }
    g_object_unref(from);
    g_object_unref(to);
    g_free(out);
    char *cleanup[] = { "rm", "-rf", "--", root, NULL }; /* (the folder made above) */
    g_spawn_sync(NULL, cleanup, NULL, G_SPAWN_SEARCH_PATH, NULL, NULL, NULL, NULL, NULL, NULL);
    g_free(root);
    return result;
}

/* The icon is found in the prefix of an installed program and beside a program which is only unpacked somewhere */
static void test_the_icon_of_the_program_is_found_where_the_program_is(void) {
    ASSERT_STR_EQ(run_program_with_icons(@"bin/cr-icon-test", nil).UTF8String, "cr-icon-test: no icon\n");
    ASSERT_STR_EQ(run_program_with_icons(@"bin/cr-icon-test", @"share/icons").UTF8String, "cr-icon-test: icon\n");
    ASSERT_STR_EQ(run_program_with_icons(@"cr-icon-test", @"icons").UTF8String, "cr-icon-test: icon\n");
}

void run_styling_tests(void) {
    RUN_TEST(test_the_icon_of_the_program_is_found_where_the_program_is);
#if CR_GTK == 3
    RUN_TEST(test_desktop_dark_preference_switches_the_appearance);
    RUN_TEST(test_desktop_accent_colour_is_the_accent_colour);
#endif
    RUN_TEST(test_style_sheets_have_no_parse_errors);
    RUN_TEST(test_default_style_makes_controls_the_size_of_appkits);
    RUN_TEST(test_text_field_height_follows_its_font);
    RUN_TEST(test_state_changes_of_controls_show_their_final_colours_at_once);
    RUN_TEST(test_accent_colour_names);
    RUN_TEST(test_accent_colour_is_the_selection_colour_of_the_theme);
    RUN_TEST(test_system_colours_have_a_light_and_a_dark_value);
    RUN_TEST(test_appearance_names);
    RUN_TEST(test_app_appearance_switches_dark_and_light);
    RUN_TEST(test_text_view_follows_the_appearance);
    RUN_TEST(test_window_made_in_dark_appearance_has_the_dark_class);
    RUN_TEST(test_text_colour_of_labels_and_fields);
    RUN_TEST(test_fonts_and_colours_in_a_locale_with_a_decimal_comma);
    RUN_TEST(test_field_of_a_cell_keeps_its_font_when_the_table_is_reloaded);
    RUN_TEST(test_controls_keep_their_font_when_they_leave_the_window_and_return);
    RUN_TEST(test_field_which_gets_its_former_font_back_in_the_window_has_it);
    RUN_TEST(test_controls_have_their_size_before_they_are_in_a_window);
}
