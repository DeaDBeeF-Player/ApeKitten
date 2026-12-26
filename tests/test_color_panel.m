/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The colour panel: its numbers (RGB and HSB, the hex notation, what may be typed), what it sends during a drag, the
 * opacity row, the fields, the keyboard, Escape, the old colour and the color wells. On all backends.
 * Suite "color_panel" ("colorpanel" on GTK). With CR_TEST_SHOTS (a folder) pictures of the window are written there.
 */
#import <Cocoa/Cocoa.h>
#import "render_view.h"
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRColorModel.h"
#import "../ApeKitten/AppKit/_CRColorPicker.h"
#import "../ApeKitten/AppKit/_CRColorPanel.h"
#import "../ApeKitten/AppKit/_CREyedropper.h"
#import "../ApeKitten/AppKit/_CREvents.h"
#import "../ApeKitten/AppKit/_CRWindow.h"
#import "../ApeKitten/AppKit/_CRContainers.h"
#import <objc/runtime.h>
#include <zlib.h>
#ifdef _WIN32
#include "win32/quiet_pump.h"
#define BACKEND "win"
#else
#import "../ApeKitten/AppKit/gtk/_cr_x11.h"
#include <dlfcn.h>
#include <stddef.h>
#if CR_GTK == 4
#define BACKEND "gtk4"
#else
#define BACKEND "gtk3"
#endif
#endif

static const _CRColorHSB kNoHue = { 0, 0, 0 };

/* --- The numbers --- */

static void test_rgb_and_hsb_convert_both_ways(void) {
    static const struct {
        _CRColorRGB rgb;
        double h, s, b;
    } known[] = {
        { { 255, 0, 0 }, 0, 1, 1 },      { { 0, 255, 0 }, 120, 1, 1 },        { { 0, 0, 255 }, 240, 1, 1 },
        { { 255, 255, 0 }, 60, 1, 1 },   { { 128, 0, 128 }, 300, 1, 0.502 },  { { 53, 132, 228 }, 212.9, 0.768, 0.894 },
        { { 46, 194, 126 }, 152.4, 0.763, 0.761 },
    };
    for (size_t i = 0; i < sizeof(known) / sizeof(known[0]); i++) {
        _CRColorHSB hsb = _CRColorHSBFromRGB(known[i].rgb, kNoHue);
        ASSERT_DOUBLE_EQ(hsb.h, known[i].h, 0.1);
        ASSERT_DOUBLE_EQ(hsb.s, known[i].s, 0.001);
        ASSERT_DOUBLE_EQ(hsb.b, known[i].b, 0.001);
    }
    int wrong = 0;
    for (int r = 0; r < 256; r += 5) {
        for (int g = 0; g < 256; g += 5) {
            for (int b = 0; b < 256; b += 5) {
                _CRColorRGB back = _CRColorRGBFromHSB(_CRColorHSBFromRGB((_CRColorRGB){ r, g, b }, kNoHue));
                if (back.r != r || back.g != g || back.b != b) wrong++;
            }
        }
    }
    ASSERT_EQ(wrong, 0);
    /* both ends of the hue are red */
    _CRColorRGB red = _CRColorRGBFromHSB((_CRColorHSB){ 360, 1, 1 });
    ASSERT_TRUE(red.r == 255 && red.g == 0 && red.b == 0);
}

static void test_a_grey_keeps_the_hue_from_before(void) {
    _CRColorHSB before = { 212, 0.5, 0.5 };
    ASSERT_DOUBLE_EQ(_CRColorHSBFromRGB((_CRColorRGB){ 0, 0, 0 }, before).h, 212, 0);
    ASSERT_DOUBLE_EQ(_CRColorHSBFromRGB((_CRColorRGB){ 90, 90, 90 }, before).h, 212, 0);
    ASSERT_DOUBLE_EQ(_CRColorHSBFromRGB((_CRColorRGB){ 0, 90, 0 }, before).h, 120, 0);
}

static BOOL hex_is(NSString *text, BOOL alpha, int r, int g, int b, int a) {
    _CRColorRGB rgb = { -1, -1, -1 };
    int got = -2;
    return _CRColorParseHex(text, alpha, &rgb, &got) && rgb.r == r && rgb.g == g && rgb.b == b && got == a;
}

static void test_hex_parser(void) {
    ASSERT_TRUE(hex_is(@"#3584E4", YES, 0x35, 0x84, 0xE4, -1));
    ASSERT_TRUE(hex_is(@"3584e4", NO, 0x35, 0x84, 0xE4, -1));
    ASSERT_TRUE(hex_is(@"  #fA0 ", NO, 0xFF, 0xAA, 0x00, -1));
    ASSERT_TRUE(hex_is(@"#3584E480", YES, 0x35, 0x84, 0xE4, 0x80));
    _CRColorRGB rgb;
    int alpha;
    ASSERT_TRUE(!_CRColorParseHex(@"#3584E480", NO, &rgb, &alpha));
    for (NSString *bad in @[ @"", @"#", @"#12", @"#1234", @"#12345", @"#1234567", @"#123456789", @"#GGGGGG", @"##12345",
                             @"red", @"12 34 56", @"#35é4E4", @"0x3584" ]) {
        ASSERT_TRUE(!_CRColorParseHex(bad, YES, &rgb, &alpha));
    }
    ASSERT_STR_EQ(_CRColorHexString((_CRColorRGB){ 0x0A, 0, 0xFF }).UTF8String, "#0A00FF");
}

static void test_number_parser(void) {
    double v = -1;
    ASSERT_TRUE(_CRColorParseNumber(@" 132 ", 255, NO, &v));
    ASSERT_DOUBLE_EQ(v, 132, 0);
    ASSERT_TRUE(_CRColorParseNumber(@"80%", 100, YES, &v));
    ASSERT_DOUBLE_EQ(v, 80, 0);
    ASSERT_TRUE(_CRColorParseNumber(@"12,5 %", 100, YES, &v));
    ASSERT_DOUBLE_EQ(v, 12.5, 1e-9);
    ASSERT_TRUE(_CRColorParseNumber(@"999", 255, NO, &v));
    ASSERT_DOUBLE_EQ(v, 255, 0);
    ASSERT_TRUE(_CRColorParseNumber(@"-4", 255, NO, &v));
    ASSERT_DOUBLE_EQ(v, 0, 0);
    for (NSString *bad in @[ @"", @"-", @".", @"abc", @"12a", @"1 2", @"1.2.3", @"80%", @"nan", @"1e2" ]) {
        ASSERT_TRUE(!_CRColorParseNumber(bad, 255, NO, &v));
    }
}

static void test_basic_colors(void) {
    _CRColorRGB white = _CRBasicColor(0, 0), black = _CRBasicColor(0, 8), blue = _CRBasicColor(3, 5);
    ASSERT_TRUE(white.r == 255 && white.g == 255 && white.b == 255);
    ASSERT_TRUE(black.r == 0 && black.g == 0 && black.b == 0);
    ASSERT_STR_EQ(_CRColorHexString(blue).UTF8String, "#249CF2");
}

/* --- The window --- */

@interface CRColorPanelTarget : NSObject {
@public
    int count, whileDragging, afterRelease;
    NSColor *last;
}
@end

@implementation CRColorPanelTarget
- (void)picked:(id)sender {
    count++;
    NSEventType type = NSApp.currentEvent.type;
    if (type == NSEventTypeLeftMouseDown || type == NSEventTypeLeftMouseDragged) whileDragging++;
    if (type == NSEventTypeLeftMouseUp) afterRelease++;
    last = [sender color];
}
@end

static void pump(int ms) {
#ifdef _WIN32
    cr_test_pump_until_quiet((unsigned)ms);
#else
    cr_test_pump_steps_until_quiet(ms, 1000);
#endif
}

static CRColorPanelTarget *g_target;

static NSColor *rgba(int r, int g, int b, double a) {
    return [NSColor colorWithSRGBRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

/* The panel, open, with a colour and a target of its own */
static void write_png(CRRender r, NSString *path);

static _CRColorPickerView *open_panel(NSColor *color, BOOL showsAlpha) {
    render_prepare_colours();
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    [panel close];
    g_target = [CRColorPanelTarget new];
    panel.target = g_target;
    panel.action = @selector(picked:);
    panel.continuous = YES;
    panel.showsAlpha = showsAlpha;
    panel.color = color;
    [panel orderFront:nil];
#ifndef _WIN32
    _cr_gtk_test_window_focus_change([panel _gtkWindowWidget], TRUE);
#endif
    pump(60);
    _CRColorPickerView *picker = [panel _crPicker];
    picker.selectedTab = 0;
    [picker.numberMenu selectItemAtIndex:0];
    [NSApp sendAction:picker.numberMenu.action to:picker.numberMenu.target from:picker.numberMenu];
    pump(20);
    return picker;
}

static void close_panel(void) {
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    [panel close];
    panel.target = nil;
    panel.action = NULL;
    panel.showsAlpha = YES;
    panel.continuous = YES;
    pump(20);
}

/* The first of the suite: the window of the panel is new then. The toolkit must not have its own idea of the focus. */
static void test_the_square_has_the_keyboard_when_the_panel_opens(void) {
    render_prepare_colours();
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSMakeRect(20, 20, 44, 24)];
    [window.contentView addSubview:well];
    [window center];
    [window makeKeyAndOrderFront:nil];
    pump(100);
    for (int time = 0; time < 2; time++) {
        [well activate:YES];
        pump(300);
        NSColorPanel *panel = [NSColorPanel sharedColorPanel];
        ASSERT_TRUE(panel.firstResponder == [panel _crPicker].square);
#ifndef _WIN32
        ASSERT_TRUE(gtk_window_get_focus(GTK_WINDOW([panel _gtkWindowWidget])) == [[panel _crPicker].square _gtkWidget]);
        /* a field which had the focus for a moment would still show its text selected */
        ASSERT_TRUE(!gtk_editable_get_selection_bounds(GTK_EDITABLE([[panel _crPicker].opacityField _gtkWidget]), NULL, NULL));
#endif
        [panel close];
        pump(50);
    }
    [window close];
}

/* A place in a part (0...1 of what it shows), in window coordinates */
static NSPoint place_in(_CRColorPickerView *picker, NSView *part, double x, double y) {
    NSRect r = [picker innerRectOfPart:part];
    return [part convertPoint:NSMakePoint(r.origin.x + x * r.size.width, r.origin.y + y * r.size.height) toView:nil];
}

static void press(_CRColorPickerView *picker, NSView *part, double x, double y) {
    _CRViewMouseDown(part, CRButtonPrimary, 1, 0, place_in(picker, part, x, y));
}

static void drag(_CRColorPickerView *picker, NSView *part, double x, double y) {
    _CRViewMouseDragged(part, 0, place_in(picker, part, x, y), 1, 1);
}

static void lift(_CRColorPickerView *picker, NSView *part, double x, double y) {
    _CRViewMouseUp(part, CRButtonPrimary, 1, 0, place_in(picker, part, x, y));
}

static void click(_CRColorPickerView *picker, NSView *part, double x, double y) {
    press(picker, part, x, y);
    lift(picker, part, x, y);
}

/* As the user does it: the text is typed over what is there, then Return, or the focus goes elsewhere */
static void enter(_CRColorPickerView *picker, NSTextField *field, NSString *text, BOOL withReturn) {
    [picker.window makeFirstResponder:field];
    pump(20);
#ifdef _WIN32
    HWND hwnd = _cr_win32_view([field _peer])->hwnd;
    SendMessageW(hwnd, EM_SETSEL, 0, -1);
    WCHAR wide[64];
    MultiByteToWideChar(CP_UTF8, 0, text.UTF8String, -1, wide, 64);
    SendMessageW(hwnd, EM_REPLACESEL, TRUE, (LPARAM)wide);
    if (withReturn) PostMessageW(hwnd, WM_KEYDOWN, VK_RETURN, 1 | ((LPARAM)MapVirtualKeyW(VK_RETURN, MAPVK_VK_TO_VSC) << 16));
#else
    GtkWidget *entry = [field _gtkWidget];
    gtk_editable_delete_text(GTK_EDITABLE(entry), 0, -1);
    _cr_gtk_test_type_text(entry, text.UTF8String);
    if (withReturn) _cr_gtk_test_activate(entry);
#endif
    pump(20);
    if (!withReturn) [picker.window makeFirstResponder:picker.square];
    pump(20);
}

#define ASSERT_COLOR(color, R, G, B, A) do { \
    NSColor *c_ = (color); \
    ASSERT_EQ((int)lround(c_.redComponent * 255), R); \
    ASSERT_EQ((int)lround(c_.greenComponent * 255), G); \
    ASSERT_EQ((int)lround(c_.blueComponent * 255), B); \
    ASSERT_DOUBLE_EQ(c_.alphaComponent, A, 0.003); \
} while (0)

static void test_a_drag_sends_every_step_and_once_more_at_the_end(void) {
    _CRColorPickerView *picker = open_panel(rgba(255, 0, 0, 1), YES);
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    ASSERT_EQ(g_target->count, 0);
    press(picker, picker.square, 0.5, 0.5);
    ASSERT_EQ(g_target->count, 1);
    ASSERT_COLOR(panel.color, 128, 64, 64, 1);
    drag(picker, picker.square, 0.75, 0.25);
    drag(picker, picker.square, 1.5, -3); /* outside: the nearest place */
    ASSERT_EQ(g_target->count, 3);
    ASSERT_EQ(g_target->whileDragging, 3);
    ASSERT_COLOR(g_target->last, 255, 0, 0, 1);
    lift(picker, picker.square, 1, 0);
    ASSERT_EQ(g_target->count, 4);
    ASSERT_EQ(g_target->afterRelease, 1);
    /* the hue */
    click(picker, picker.hueBar, 0.5, 1.0 / 3);
    ASSERT_COLOR(panel.color, 0, 255, 0, 1);
    ASSERT_STR_EQ(picker.hexField.stringValue.UTF8String, "00FF00");
    /* nothing changed: nothing is sent */
    int before = g_target->count;
    click(picker, picker.square, 1, 0);
    ASSERT_EQ(g_target->count, before);
    close_panel();
}

static void test_a_drag_sends_only_its_end_when_not_continuous(void) {
    _CRColorPickerView *picker = open_panel(rgba(255, 0, 0, 1), YES);
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    panel.continuous = NO;
    press(picker, picker.square, 0.5, 0.5);
    drag(picker, picker.square, 0.6, 0.5);
    drag(picker, picker.square, 0.5, 0);
    ASSERT_EQ(g_target->count, 0);
    ASSERT_COLOR(panel.color, 255, 128, 128, 1); /* the panel has it already */
    lift(picker, picker.square, 0.5, 0);
    ASSERT_EQ(g_target->count, 1);
    ASSERT_COLOR(g_target->last, 255, 128, 128, 1);
    close_panel();
}

static void test_the_hue_marker_stays_when_the_color_turns_black(void) {
    _CRColorPickerView *picker = open_panel(rgba(0, 0, 255, 1), YES);
    click(picker, picker.square, 0, 1);
    ASSERT_COLOR([NSColorPanel sharedColorPanel].color, 0, 0, 0, 1);
    ASSERT_DOUBLE_EQ(picker.hsb.h, 240, 0.01);
    enter(picker, picker.hexField, @"#808080", YES);
    ASSERT_DOUBLE_EQ(picker.hsb.h, 240, 0.01);
    click(picker, picker.square, 1, 0);
    ASSERT_COLOR([NSColorPanel sharedColorPanel].color, 0, 0, 255, 1);
    close_panel();
}

static void test_the_opacity_row_is_there_only_with_shows_alpha(void) {
    _CRColorPickerView *picker = open_panel(rgba(53, 132, 228, 0.8), YES);
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    ASSERT_TRUE(!picker.opacityBar.hidden && !picker.opacityField.hidden);
    ASSERT_STR_EQ(picker.opacityField.stringValue.UTF8String, "80%");
    NSSize with = panel.contentView.frame.size;
    ASSERT_DOUBLE_EQ(with.width, 294, 0);
    click(picker, picker.opacityBar, 0.25, 0.5);
    ASSERT_COLOR(panel.color, 53, 132, 228, 0.25);
    enter(picker, picker.opacityField, @"60", YES);
    ASSERT_COLOR(panel.color, 53, 132, 228, 0.6);
    ASSERT_STR_EQ(picker.opacityField.stringValue.UTF8String, "60%");

    panel.showsAlpha = NO;
    pump(80);
    ASSERT_TRUE(picker.opacityBar.hidden && picker.opacityField.hidden);
    NSSize without = panel.contentView.frame.size;
    ASSERT_DOUBLE_EQ(without.width, 294, 0);
    ASSERT_DOUBLE_EQ(with.height - without.height, 36, 0);
    /* eight digits are no colour then */
    enter(picker, picker.hexField, @"#11223344", YES);
    ASSERT_STR_EQ(picker.hexField.stringValue.UTF8String, "3584E4");
    close_panel();
}

static void test_fields_take_colors_and_refuse_nonsense(void) {
    _CRColorPickerView *picker = open_panel(rgba(53, 132, 228, 1), YES);
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    enter(picker, picker.hexField, @"fa0", YES);
    ASSERT_COLOR(panel.color, 255, 170, 0, 1);
    ASSERT_STR_EQ(picker.hexField.stringValue.UTF8String, "FFAA00");
    ASSERT_EQ(g_target->count, 1);
    enter(picker, picker.hexField, @" #ffaa00", YES); /* the same colour: only the "#" goes */
    ASSERT_STR_EQ(picker.hexField.stringValue.UTF8String, "FFAA00");
    ASSERT_EQ(g_target->count, 1);
    enter(picker, picker.hexField, @"#10203080", NO); /* the focus leaves the field */
    ASSERT_COLOR(panel.color, 16, 32, 48, 128 / 255.0);
    ASSERT_EQ(g_target->count, 2);
    for (NSString *bad in @[ @"nonsense", @"", @"#12" ]) {
        enter(picker, picker.hexField, bad, YES);
        ASSERT_STR_EQ(picker.hexField.stringValue.UTF8String, "102030");
    }
    enter(picker, picker.numberFields[1], @"x", NO);
    ASSERT_STR_EQ(picker.numberFields[1].stringValue.UTF8String, "32");
    ASSERT_EQ(g_target->count, 2);
    enter(picker, picker.numberFields[0], @"300", YES); /* the greatest one there is */
    ASSERT_COLOR(panel.color, 255, 32, 48, 128 / 255.0);
    ASSERT_STR_EQ(picker.numberFields[0].stringValue.UTF8String, "255");

    [picker.numberMenu selectItemAtIndex:1];
    [NSApp sendAction:picker.numberMenu.action to:picker.numberMenu.target from:picker.numberMenu];
    ASSERT_STR_EQ(picker.numberFields[0].stringValue.UTF8String, "356");
    ASSERT_STR_EQ(picker.numberFields[1].stringValue.UTF8String, "87");
    ASSERT_STR_EQ(picker.numberFields[2].stringValue.UTF8String, "100");
    ASSERT_EQ(g_target->count, 3); /* the menu changes no colour */
    enter(picker, picker.numberFields[0], @"120", YES);
    enter(picker, picker.numberFields[1], @"100", YES);
    ASSERT_COLOR(panel.color, 0, 255, 0, 128 / 255.0);
    close_panel();
}

static void test_the_old_color_comes_back_with_its_opacity(void) {
    NSColor *old = [NSColor colorWithSRGBRed:0.1234 green:0.5 blue:0.75 alpha:0.4];
    _CRColorPickerView *picker = open_panel(old, YES);
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    click(picker, picker.square, 0.9, 0.1);
    click(picker, picker.opacityBar, 1, 0.5);
    ASSERT_DOUBLE_EQ(panel.color.alphaComponent, 1, 0);
    int before = g_target->count;
    click(picker, picker.oldAndNew, 0.75, 0.5); /* the new one: nothing */
    ASSERT_EQ(g_target->count, before);
    click(picker, picker.oldAndNew, 0.25, 0.5);
    ASSERT_EQ(g_target->count, before + 1);
    ASSERT_DOUBLE_EQ(panel.color.redComponent, 0.1234, 1e-9);
    ASSERT_DOUBLE_EQ(panel.color.alphaComponent, 0.4, 1e-9);
    close_panel();
}

static void test_basic_colors_tab(void) {
    _CRColorPickerView *picker = open_panel(rgba(53, 132, 228, 0.5), YES);
    ASSERT_TRUE(picker.swatches.hidden && !picker.square.hidden && !picker.hueBar.hidden);
    click(picker, picker.tabs, 0.75, 0.5);
    ASSERT_EQ(picker.selectedTab, 1);
    ASSERT_TRUE(!picker.swatches.hidden && picker.square.hidden && picker.hueBar.hidden);
    ASSERT_EQ(g_target->count, 0);
    pump(30);
    click(picker, picker.swatches, 5.5 / 9, 3.5 / 6);
    ASSERT_COLOR([NSColorPanel sharedColorPanel].color, 0x24, 0x9C, 0xF2, 0.5);
    ASSERT_EQ(g_target->count, 1);
    _CRViewKeyDown(picker.swatches, CRKeyRight, 0, 0);
    ASSERT_STR_EQ(picker.hexField.stringValue.UTF8String, _CRColorHexString(_CRBasicColor(3, 6)).UTF8String + 1);
    click(picker, picker.tabs, 0.25, 0.5);
    ASSERT_EQ(picker.selectedTab, 0);
    close_panel();
}

static void test_arrow_keys_move_the_markers(void) {
    _CRColorPickerView *picker = open_panel(rgba(255, 0, 0, 1), YES);
    ASSERT_TRUE(picker.window.firstResponder == picker.square);
    _CRViewKeyDown(picker.square, CRKeyLeft, 0, 0);
    ASSERT_DOUBLE_EQ(picker.hsb.s, 0.99, 1e-9);
    _CRViewKeyDown(picker.square, CRKeyLeft, 0, NSEventModifierFlagShift);
    ASSERT_DOUBLE_EQ(picker.hsb.s, 0.89, 1e-9);
    _CRViewKeyDown(picker.square, CRKeyDown, 0, NSEventModifierFlagShift);
    ASSERT_DOUBLE_EQ(picker.hsb.b, 0.9, 1e-9);
    _CRViewKeyDown(picker.hueBar, CRKeyDown, 0, 0);
    ASSERT_DOUBLE_EQ(picker.hsb.h, 1, 1e-9);
    _CRViewKeyDown(picker.hueBar, CRKeyUp, 0, NSEventModifierFlagShift);
    ASSERT_DOUBLE_EQ(picker.hsb.h, 0, 1e-9);
    _CRViewKeyDown(picker.opacityBar, CRKeyLeft, 0, NSEventModifierFlagShift);
    ASSERT_DOUBLE_EQ([NSColorPanel sharedColorPanel].color.alphaComponent, 0.9, 1e-9);
    ASSERT_EQ(g_target->whileDragging, 0);
    close_panel();
}

/* Tab goes through all the parts, in the order in which they are read, and round again */
static void test_tab_goes_through_all_parts(void) {
    _CRColorPickerView *picker = open_panel(rgba(255, 0, 0, 1), YES);
    NSMutableArray *order = [NSMutableArray arrayWithObjects:picker.square, picker.hueBar, picker.opacityBar, picker.opacityField, nil];
    if (!picker.eyedropper.hidden) [order addObject:picker.eyedropper];
    [order addObjectsFromArray:@[ picker.oldAndNew, picker.hexField, picker.numberMenu ]];
    [order addObjectsFromArray:picker.numberFields];
    [order addObject:picker.tabs];
    [order addObject:picker.square];
    for (NSUInteger i = 0; i < order.count; i++) {
        if (picker.window.firstResponder != order[i]) {
            fprintf(stderr, "stop %d is a %s\n", (int)i, class_getName(object_getClass(picker.window.firstResponder)));
        }
        ASSERT_TRUE(picker.window.firstResponder == order[i]);
        [picker.window selectNextKeyView:nil];
        pump(20);
    }
    close_panel();
}

static void send_escape(NSView *view) {
    _CRWindowKeyPressed(view.window, [view _peer], CRKeyEscape, 0, 0);
    pump(30);
}

static void test_escape_closes_the_panel_and_keeps_the_color(void) {
    _CRColorPickerView *picker = open_panel(rgba(255, 0, 0, 1), YES);
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    click(picker, picker.square, 1, 0.5);
    int sent = g_target->count;
    ASSERT_TRUE(panel.visible);
    send_escape(picker.square);
    ASSERT_TRUE(!panel.visible);
    ASSERT_COLOR(panel.color, 128, 0, 0, 1);
    ASSERT_EQ(g_target->count, sent);

    /* also in a field, whose text is dropped when it was not entered */
    [panel orderFront:nil];
    pump(60);
    ASSERT_TRUE(panel.visible);
    [panel makeFirstResponder:picker.hexField];
    pump(20);
#ifdef _WIN32
    SendMessageW(_cr_win32_view([picker.hexField _peer])->hwnd, EM_REPLACESEL, TRUE, (LPARAM)L"12");
#else
    _cr_gtk_test_type_text([picker.hexField _gtkWidget], "12");
#endif
    pump(20);
    send_escape(picker.hexField);
    ASSERT_TRUE(!panel.visible);
    ASSERT_COLOR(panel.color, 128, 0, 0, 1);
    ASSERT_EQ(g_target->count, sent);
    ASSERT_STR_EQ(picker.hexField.stringValue.UTF8String, "800000");
    close_panel();
}

/* --- The color wells --- */

static void test_wells_share_the_panel(void) {
    close_panel();
    render_prepare_colours();
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 80)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSColorWell *first = [[NSColorWell alloc] initWithFrame:NSMakeRect(10, 20, 44, 24)];
    NSColorWell *second = [[NSColorWell alloc] initWithFrame:NSMakeRect(80, 20, 44, 24)];
    CRColorPanelTarget *one = [CRColorPanelTarget new], *two = [CRColorPanelTarget new];
    first.target = one;
    second.target = two;
    first.action = second.action = @selector(picked:);
    first.color = rgba(255, 0, 0, 1);
    second.color = rgba(0, 0, 255, 0.5);
    [window.contentView addSubview:first];
    [window.contentView addSubview:second];
    [window makeKeyAndOrderFront:nil];
    pump(40);
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    [first _peerClicked];
    pump(40);
    ASSERT_TRUE(panel.visible && first.active && !second.active);
    ASSERT_COLOR(panel.color, 255, 0, 0, 1);
    _CRColorPickerView *picker = [panel _crPicker];
    press(picker, picker.square, 1, 0.5);
    ASSERT_EQ(one->count, 1);
    ASSERT_COLOR(first.color, 128, 0, 0, 1);
    first.continuous = NO;
    drag(picker, picker.square, 1, 0.25);
    ASSERT_EQ(one->count, 1);
    ASSERT_COLOR(first.color, 191, 0, 0, 1); /* the well shows it already */
    lift(picker, picker.square, 1, 0.25);
    ASSERT_EQ(one->count, 2);

    [second _peerClicked];
    pump(40);
    ASSERT_TRUE(!first.active && second.active);
    ASSERT_COLOR(panel.color, 0, 0, 255, 0.5);
    click(picker, picker.square, 1, 0.5);
    ASSERT_COLOR(second.color, 0, 0, 128, 0.5);
    ASSERT_COLOR(first.color, 191, 0, 0, 1);
    ASSERT_EQ(one->count, 2);
    click(picker, picker.oldAndNew, 0.25, 0.5); /* the one the second well had */
    ASSERT_COLOR(second.color, 0, 0, 255, 0.5);

    second.color = rgba(0, 255, 0, 1); /* by the program: the panel follows, nothing is sent */
    int sent = two->count;
    ASSERT_COLOR(panel.color, 0, 255, 0, 1);
    ASSERT_EQ(two->count, sent);

    [panel close];
    pump(20);
    ASSERT_TRUE(!second.active);
    /* a panel which the program opens has no well */
    [panel orderFront:nil];
    pump(20);
    click(picker, picker.square, 0, 0);
    ASSERT_COLOR(second.color, 0, 255, 0, 1);
    close_panel();
    [window close];
    pump(20);
}

/* --- Where the panel opens --- */

static void test_the_place_beside_a_rectangle(void) {
    NSRect area = NSMakeRect(0, 40, 1000, 760);
    NSSize size = NSMakeSize(300, 400);
#define ASSERT_PLACE(X, Y, W, H, LEFT, TOP) do { \
        NSPoint p_ = _CRColorPanelPlace(NSMakeRect(X, Y, W, H), size, area); \
        ASSERT_DOUBLE_EQ(p_.x, LEFT, 0); \
        ASSERT_DOUBLE_EQ(p_.y, TOP, 0); \
    } while (0)
    ASSERT_PLACE(300, 500, 100, 100, 412, 600); /* on the right, the tops in line */
    ASSERT_PLACE(700, 500, 100, 100, 388, 600); /* no room: on the left */
    ASSERT_PLACE(300, 60, 100, 100, 412, 440);  /* not below the bottom of the area */
    ASSERT_PLACE(300, 750, 100, 100, 412, 800); /* nor above its top */
    ASSERT_PLACE(200, 600, 600, 100, 200, 588); /* wide: below */
    ASSERT_PLACE(200, 100, 600, 100, 200, 612); /* wide and low: above */
    ASSERT_PLACE(100, 50, 850, 700, 100, 800);  /* no room anywhere: at least on the screen */
#undef ASSERT_PLACE
}

/* The whole panel on the screen, with its title bar and borders */
static NSRect panel_on_screen(void) {
    NSWindow *panel = [NSColorPanel sharedColorPanel];
    NSRect frame = panel.frame;
    NSPoint offset = [panel _placementOffset];
    return NSMakeRect(frame.origin.x + offset.x, frame.origin.y, frame.size.width - 2 * offset.x, frame.size.height + offset.y);
}

static void print_place(const char *what, NSRect r, NSRect panel) {
    fprintf(stderr, "  place: %s %g...%g, %g...%g, panel %g...%g, %g...%g\n", what, NSMinX(r), NSMaxX(r), NSMinY(r), NSMaxY(r),
            NSMinX(panel), NSMaxX(panel), NSMinY(panel), NSMaxY(panel));
}

static void test_the_panel_opens_beside_the_well(void) {
    close_panel();
    render_prepare_colours();
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    ASSERT_TRUE(![panel _placeWasChosen]); /* (no other test may have placed it before) */
    NSRect area = [NSScreen mainScreen].visibleFrame;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMinX(area) + 100, NSMidY(area), 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSMakeRect(20, 60, 44, 24)];
    NSColorWell *other = [[NSColorWell alloc] initWithFrame:NSMakeRect(20, 20, 44, 24)];
    [window.contentView addSubview:well];
    [window.contentView addSubview:other];
    [window makeKeyAndOrderFront:nil];
    pump(200);
    for (int right = 0; right < 2; right++) {
        if (right) [window setFrameOrigin:NSMakePoint(NSMaxX(area) - 210, NSMidY(area))];
        pump(200);
        [well activate:YES];
        pump(400);
        NSRect at = [window convertRectToScreen:[well convertRect:well.bounds toView:nil]], whole = panel_on_screen();
        print_place("well", at, whole);
        if (right) ASSERT_TRUE(NSMaxX(whole) <= NSMinX(at) && NSMaxX(whole) > NSMinX(at) - 40);
        else ASSERT_TRUE(NSMinX(whole) >= NSMaxX(at) && NSMinX(whole) < NSMaxX(at) + 40);
        ASSERT_TRUE(NSContainsRect(area, whole));
        [panel close];
        pump(50);
    }

    /* in a popover: beside all of it */
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = [NSViewController new];
    popover.contentViewController.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 120, 60)];
    popover.contentSize = NSMakeSize(120, 60);
    NSColorWell *inside = [[NSColorWell alloc] initWithFrame:NSMakeRect(10, 10, 44, 24)];
    [popover.contentViewController.view addSubview:inside];
    [window setFrameOrigin:NSMakePoint(NSMinX(area) + 100, NSMidY(area))];
    pump(200);
    [popover showRelativeToRect:NSMakeRect(80, 40, 40, 20) ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
    pump(500);
    NSRect bubble;
    ASSERT_TRUE(_crb_view_popover_frame([inside _peer], &bubble));
    ASSERT_TRUE(bubble.size.width >= 120 && bubble.size.height >= 60);
    [inside activate:YES];
    pump(400);
    NSRect whole = panel_on_screen();
    print_place("popover", bubble, whole);
    ASSERT_TRUE(NSMinX(whole) >= NSMaxX(bubble) && NSMinX(whole) < NSMaxX(bubble) + 40);
    ASSERT_TRUE(NSContainsRect(area, whole));
    [popover close];
    [panel close];
    pump(50);

    /* the user moves it (nothing the program knows of): it stays there, for another well and when it is opened again */
    [well activate:YES];
    pump(500);
    NSRect first = panel_on_screen();
    NSPoint to = NSMakePoint(NSMaxX(area) - 400, NSMaxY(area) - 30);
    ASSERT_TRUE(fabs(first.origin.x - to.x) > 50);
    _crb_window_move_to([panel _windowPeer], to, (int)first.size.width, (int)first.size.height);
    pump(300);
    NSPoint moved = panel_on_screen().origin;
    ASSERT_DOUBLE_EQ(moved.x, to.x, 2);
    [other activate:YES];
    pump(100);
    ASSERT_DOUBLE_EQ(panel_on_screen().origin.x, moved.x, 1);
    ASSERT_DOUBLE_EQ(panel_on_screen().origin.y, moved.y, 1);
    for (int time = 0; time < 2; time++) {
        [panel close];
        pump(100);
        [well activate:YES];
        pump(500);
        ASSERT_DOUBLE_EQ(panel_on_screen().origin.x, moved.x, 1);
        ASSERT_DOUBLE_EQ(panel_on_screen().origin.y, moved.y, 1);
    }
    [panel close];
    [window close];
    pump(20);
}

/* The panel belongs to the window of the well, and is there again after that one is gone */
static void test_the_panel_outlives_the_window_of_the_well(void) {
    close_panel();
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    @autoreleasepool {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 80)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSMakeRect(10, 20, 44, 24)];
        [window.contentView addSubview:well];
        [window makeKeyAndOrderFront:nil];
        pump(40);
        [well _peerClicked];
        pump(40);
        ASSERT_TRUE(panel.visible);
        [window close];
    }
    pump(40);
    ASSERT_TRUE(panel.visible);
    ASSERT_TRUE([panel _windowPeer] != NULL);
    close_panel();
    [panel orderFront:nil];
    pump(40);
    ASSERT_TRUE(panel.visible);
    close_panel();
}

/* --- What is drawn --- */

static void test_the_square_shows_the_hue_and_the_marker(void) {
    _CRColorPickerView *picker = open_panel(rgba(255, 0, 0, 1), YES);
    click(picker, picker.square, 0.5, 0.5);
    pump(40);
    CRRender r = render_view(picker);
    ASSERT_EQ(r.width, 294);
    NSRect square = render_rect_of(picker, picker.square, [picker innerRectOfPart:picker.square]);
    int x = (int)square.origin.x, y = (int)square.origin.y;
    ASSERT_EQ(x, 12);
    ASSERT_EQ(y, 48);
    ASSERT_TRUE(render_colour_distance(render_pixel(r, x + 236, y + 3), 0xFF0000) < 30);
    ASSERT_TRUE(render_colour_distance(render_pixel(r, x + 3, y + 3), 0xFFFFFF) < 30);
    ASSERT_TRUE(render_colour_distance(render_pixel(r, x + 120, y + 176), 0x000000) < 30);
    /* the white ring, and the colour itself in the middle of it */
    ASSERT_TRUE(render_colour_distance(render_pixel(r, x + 126, y + 90), 0xFFFFFF) < 60);
    ASSERT_TRUE(render_colour_distance(render_pixel(r, x + 120, y + 90), 0x804040) < 20);
    render_free(r);
    close_panel();
}

/* The "#" is a label before the field, as the letters are before the numbers; the field gives up the room for it */
static void test_the_hash_is_a_label_before_the_hex_field(void) {
    _CRColorPickerView *picker = open_panel(rgba(255, 255, 255, 1), YES);
    for (int shown = 1; shown >= 0; shown--) {
        picker.showsEyedropper = shown;
        pump(60);
        CRRender r = render_view(picker);
        NSRect field = render_rect_of(picker, picker.hexField, picker.hexField.bounds);
        NSRect number = render_rect_of(picker, picker.numberFields[0], picker.numberFields[0].bounds);
        NSRect before = NSMakeRect(field.origin.x - 14, field.origin.y, 12, field.size.height);
        int ink = render_ink(r, before);
        int letter = render_ink(r, NSMakeRect(number.origin.x - 14, number.origin.y, 12, number.size.height));
        render_free(r);
        fprintf(stderr, "  ink of the # %d, of the R %d, field %g wide\n", ink, letter, field.size.width);
        ASSERT_TRUE(ink > 5 && letter > 5);
        ASSERT_DOUBLE_EQ(NSMaxX(field), 282, 0);
        ASSERT_TRUE(field.size.width >= 100);
    }
    close_panel();
}

/* How much darker than the paper beside it a pixel is, 0...100: the outline of a handle, if it is there */
static int darker(CRRender r, double x, double y) {
    int paper = (int)(render_pixel(r, 3, 40) & 255), here = (int)(render_pixel(r, (int)x, (int)y) & 255);
    return (paper - here) * 100 / paper;
}

/* At the ends of its range a handle reaches out of what its part shows: nothing of its outline is cut off there. The
   outline of a bar's handle ends in the middle of the pixel which is looked at, that of the ring at its far edge. */
static void test_the_handles_are_whole_at_the_ends(void) {
    _CRColorPickerView *picker = open_panel(rgba(255, 0, 0, 1), YES);
    NSRect hue = render_rect_of(picker, picker.hueBar, [picker innerRectOfPart:picker.hueBar]);
    NSRect opacity = render_rect_of(picker, picker.opacityBar, [picker innerRectOfPart:picker.opacityBar]);
    NSRect square = render_rect_of(picker, picker.square, [picker innerRectOfPart:picker.square]);
    /* the bars are where the other controls are: the edges of the tabs, of the square and of the fields */
    ASSERT_DOUBLE_EQ(NSMinX(opacity), 12, 0);
    ASSERT_DOUBLE_EQ(NSMaxX(hue), 282, 0);
    ASSERT_DOUBLE_EQ(NSMinY(hue), NSMinY(square), 0);
    ASSERT_DOUBLE_EQ(NSMaxY(hue), NSMaxY(square), 0);
    for (int end = 0; end < 2; end++) {
        click(picker, picker.square, 0.5, 0.5);
        click(picker, picker.hueBar, 0.5, end);
        click(picker, picker.opacityBar, end, 0.5);
        ASSERT_DOUBLE_EQ(picker.hsb.h, end * 360, 0);
        ASSERT_DOUBLE_EQ([NSColorPanel sharedColorPanel].color.alphaComponent, end, 0);
        /* the part of the handle which is beyond the end is the part's for the mouse too */
        ASSERT_TRUE([picker hitTest:place_in(picker, picker.hueBar, 0.5, end ? 1.02 : -0.02)] == picker.hueBar);
        ASSERT_TRUE([picker hitTest:place_in(picker, picker.opacityBar, end ? 1.02 : -0.02, 0.5)] == picker.opacityBar);
        pump(40);
        CRRender r = render_view(picker);
        int atHue = darker(r, NSMidX(hue), end ? NSMaxY(hue) + 5 : NSMinY(hue) - 6);
        int atOpacity = darker(r, end ? NSMaxX(opacity) + 5 : NSMinX(opacity) - 6, NSMidY(opacity));
        render_free(r);
        fprintf(stderr, "  end %d: outline of the hue %d%%, of the opacity %d%%\n", end, atHue, atOpacity);
        ASSERT_TRUE(atHue > 20);
        ASSERT_TRUE(atOpacity > 20);
    }
    click(picker, picker.hueBar, 0.5, 0.5); /* (at the ends its handle meets the ring in the corner) */
    for (int corner = 0; corner < 4; corner++) {
        int right = corner & 1, bottom = corner >> 1;
        click(picker, picker.square, right, bottom);
        pump(40);
        CRRender r = render_view(picker);
        int atX = darker(r, right ? NSMaxX(square) + 7 : NSMinX(square) - 8, bottom ? NSMaxY(square) - 1 : NSMinY(square));
        int atY = darker(r, right ? NSMaxX(square) - 1 : NSMinX(square), bottom ? NSMaxY(square) + 7 : NSMinY(square) - 8);
        render_free(r);
        fprintf(stderr, "  corner %d: outline of the ring %d%%, %d%%\n", corner, atX, atY);
        ASSERT_TRUE(atX > 40);
        ASSERT_TRUE(atY > 40);
    }
    close_panel();
}

/* --- The eyedropper --- */

/* The colour of a place of the tests' screen */
static uint32_t shot_pixel(int x, int y) {
    return (uint32_t)(((x * 5) & 255) << 16 | ((y * 7) & 255) << 8 | ((x / 16 + y / 16) & 1 ? 0xC0 : 0x40));
}

static void fill_shot(uint32_t *pixels, int width, int height) {
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) pixels[(size_t)y * (size_t)width + (size_t)x] = shot_pixel(x, y);
    }
}

static _CREyedropperPicture *new_picture(int width, int height) {
    uint32_t *pixels = malloc((size_t)width * (size_t)height * 4);
    fill_shot(pixels, width, height);
    return [[_CREyedropperPicture alloc] initWithPixels:pixels width:width height:height];
}

static unsigned picture_pixel(_CREyedropperPicture *p, int x, int y) {
    return p.pixels[y * p.width + x] & 0xffffff;
}

static int same_as_shot(_CREyedropperPicture *p) {
    int other = 0;
    for (int y = 0; y < p.height; y++) {
        for (int x = 0; x < p.width; x++) other += picture_pixel(p, x, y) != shot_pixel(x, y);
    }
    return other;
}

static void test_the_lens_magnifies_the_place_of_the_pointer(void) {
    for (int scale = 1; scale <= 2; scale++) {
        _CREyedropperPicture *p = new_picture(700, 600);
        NSRect screen = NSMakeRect(0, 0, 700, 600);
        ASSERT_EQ(same_as_shot(p), 0);
        NSRect first = [p moveLensToX:300 y:280 scale:scale screen:screen];
        ASSERT_TRUE(NSPointInRect(NSMakePoint(300, 280), first) && first.size.width >= 121 * scale);
        int cell = 11 * scale;
        for (int dy = -4; dy <= 4; dy += 2) {
            for (int dx = -2; dx <= 2; dx++) {
                /* (the right and lower part of a cell: the lines between them are at its left and top) */
                int x = 300 + dx * cell + cell / 4, y = 280 + dy * cell + cell / 4;
                ASSERT_TRUE(render_colour_distance(picture_pixel(p, x, y), shot_pixel(300 + dx, 280 + dy)) < 4);
            }
        }
        /* moved: nothing of it is left behind */
        NSRect second = [p moveLensToX:330 y:290 scale:scale screen:screen];
        ASSERT_TRUE(NSContainsRect(second, first));
        [p moveLensToX:-5000 y:-5000 scale:scale screen:screen];
        ASSERT_EQ(same_as_shot(p), 0);
        /* over an edge: the value is on the other side of the lens, dark with white text */
        [p moveLensToX:350 y:595 scale:scale screen:screen];
        ASSERT_EQ(picture_pixel(p, 350, 595 - (int)(82 * scale) - 8 * scale), 0x1b1b1b);
        [p moveLensToX:350 y:300 scale:scale screen:screen];
        ASSERT_EQ(picture_pixel(p, 350, 300 + (int)(82 * scale) + 8 * scale), 0x1b1b1b);
        _CRColorRGB rgb = [p colorAtX:350 y:300];
        ASSERT_EQ((unsigned)(rgb.r << 16 | rgb.g << 8 | rgb.b), shot_pixel(350, 300));
    }
}

#ifdef _WIN32
extern void (*_cr_win32_eyedropper_test_shot)(uint32_t *pixels, int width, int height);
extern HWND _cr_win32_eyedropper_window(void);

static void test_eyedropper_takes_a_pixel_of_the_screen(void) {
    _cr_win32_eyedropper_test_shot = fill_shot;
    _CRColorPickerView *picker = open_panel(rgba(53, 132, 228, 0.5), YES);
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    ASSERT_TRUE(!picker.eyedropper.hidden);
    click(picker, picker.eyedropper, 0.5, 0.5);
    HWND hwnd = _cr_win32_eyedropper_window();
    ASSERT_TRUE(hwnd != NULL && IsWindowVisible(hwnd));
    RECT r;
    GetWindowRect(hwnd, &r);
    ASSERT_EQ(r.right - r.left, GetSystemMetrics(SM_CXVIRTUALSCREEN));
    pump(50);
    PostMessageW(hwnd, WM_MOUSEMOVE, 0, MAKELPARAM(200, 150));
    pump(50);
    const char *folder = getenv("CR_TEST_SHOTS");
    if (folder) {
        CRRender lens = { 400, 300, calloc(400 * 300, 4) };
        HDC dc = GetDC(hwnd);
        for (int y = 0; y < 300; y++) {
            for (int x = 0; x < 400; x++) {
                COLORREF c = GetPixel(dc, x, y);
                lens.pixels[y * 400 + x] = (unsigned)(GetRValue(c) << 16 | GetGValue(c) << 8 | GetBValue(c));
            }
        }
        ReleaseDC(hwnd, dc);
        write_png(lens, [NSString stringWithFormat:@"%s/colorpanel-win-eyedropper.png", folder]);
        render_free(lens);
    }
    PostMessageW(hwnd, WM_LBUTTONUP, 0, MAKELPARAM(200, 150)); /* the end of an earlier press: nothing */
    pump(20);
    ASSERT_TRUE(_cr_win32_eyedropper_window() == hwnd);
    PostMessageW(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(210, 150));
    PostMessageW(hwnd, WM_LBUTTONUP, 0, MAKELPARAM(210, 151));
    pump(50);
    ASSERT_TRUE(_cr_win32_eyedropper_window() == NULL && !IsWindow(hwnd));
    unsigned expected = shot_pixel(210, 151);
    ASSERT_COLOR(panel.color, (int)(expected >> 16), (int)((expected >> 8) & 255), (int)(expected & 255), 0.5);
    ASSERT_EQ(g_target->count, 1);
    ASSERT_TRUE(panel.visible);

    /* Escape cancels only the eyedropper */
    click(picker, picker.eyedropper, 0.5, 0.5);
    hwnd = _cr_win32_eyedropper_window();
    ASSERT_TRUE(hwnd != NULL);
    PostMessageW(hwnd, WM_KEYDOWN, VK_ESCAPE, 1);
    pump(50);
    ASSERT_TRUE(!IsWindow(hwnd));
    ASSERT_TRUE(panel.visible);
    ASSERT_EQ(g_target->count, 1);

    /* it goes with the panel, and with the activation */
    click(picker, picker.eyedropper, 0.5, 0.5);
    hwnd = _cr_win32_eyedropper_window();
    [panel close];
    ASSERT_TRUE(hwnd != NULL && !IsWindow(hwnd));
    [panel orderFront:nil];
    pump(50);
    click(picker, picker.eyedropper, 0.5, 0.5);
    hwnd = _cr_win32_eyedropper_window();
    SendMessageW(hwnd, WM_ACTIVATE, WA_INACTIVE, 0);
    ASSERT_TRUE(hwnd != NULL && !IsWindow(hwnd));
    ASSERT_EQ(g_target->count, 1);
    close_panel();
    _cr_win32_eyedropper_test_shot = NULL;
}
#else

/* A connection to the X server besides GTK's, which moves the pointer and presses keys (XTEST) */
static struct {
    void *display;
    int (*motion)(void *, int, int, int, unsigned long);
    int (*button)(void *, unsigned, int, unsigned long);
    int (*key)(void *, unsigned, int, unsigned long);
    unsigned char (*keycode)(void *, unsigned long);
    int (*sync)(void *, int);
    int (*close)(void *);
} g_user;

static BOOL user_arrives(void) {
    if (strcmp(G_OBJECT_TYPE_NAME(gdk_display_get_default()), "GdkX11Display") != 0) return NO;
    void *x = dlopen("libX11.so.6", RTLD_LAZY), *test = dlopen("libXtst.so.6", RTLD_LAZY);
    if (!x || !test) return NO;
    void *(*open)(const char *) = (void *(*)(const char *))dlsym(x, "XOpenDisplay");
    *(void **)&g_user.keycode = dlsym(x, "XKeysymToKeycode");
    *(void **)&g_user.sync = dlsym(x, "XSync");
    *(void **)&g_user.close = dlsym(x, "XCloseDisplay");
    *(void **)&g_user.motion = dlsym(test, "XTestFakeMotionEvent");
    *(void **)&g_user.button = dlsym(test, "XTestFakeButtonEvent");
    *(void **)&g_user.key = dlsym(test, "XTestFakeKeyEvent");
    g_user.display = open(gdk_display_get_name(gdk_display_get_default()));
    return g_user.display != NULL && g_user.motion && g_user.button && g_user.key;
}

static void user_points(int x, int y) {
    g_user.motion(g_user.display, -1, x, y, 0);
    g_user.sync(g_user.display, 0);
    pump(60);
}

static void user_clicks(unsigned button) {
    g_user.button(g_user.display, button, 1, 0);
    g_user.button(g_user.display, button, 0, 0);
    g_user.sync(g_user.display, 0);
    pump(100);
}

static void user_presses_escape(void) {
    unsigned code = g_user.keycode(g_user.display, _CRXKeyEscape);
    g_user.key(g_user.display, code, 1, 0);
    g_user.key(g_user.display, code, 0, 0);
    g_user.sync(g_user.display, 0);
    pump(100);
}

/* What is on the screen */
static CRRender screen_part(int left, int top, int width, int height) {
    void *x = dlopen("libX11.so.6", RTLD_LAZY);
    _CRXImage *(*get)(void *, _CRXID, int, int, unsigned, unsigned, unsigned long, int) =
        (_CRXImage *(*)(void *, _CRXID, int, int, unsigned, unsigned, unsigned long, int))dlsym(x, "XGetImage");
    _CRXID (*root)(void *) = (_CRXID (*)(void *))dlsym(x, "XDefaultRootWindow");
    _CRXImage *image = get(g_user.display, root(g_user.display), left, top, (unsigned)width, (unsigned)height, ~0UL, _CRXZPixmap);
    CRRender r = { width, height, calloc((size_t)width * (size_t)height, 4) };
    for (int y = 0; image && y < height; y++) {
        const unsigned *row = (const unsigned *)(void *)(image->data + y * image->bytes_per_line);
        for (int i = 0; i < width; i++) r.pixels[y * width + i] = row[i] & 0xffffff;
    }
    if (image) image->f.destroy_image(image);
    return r;
}

static void test_eyedropper_takes_a_pixel_of_the_screen(void) {
    render_prepare_colours();
    if (!user_arrives()) SKIP_TEST("no X server with XTEST");
    CGFloat scale = [NSScreen mainScreen].backingScaleFactor;
    /* a window with two colours to pick from */
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSBox *left = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 150, 200)];
    NSBox *right = [[NSBox alloc] initWithFrame:NSMakeRect(150, 0, 150, 200)];
    left.boxType = right.boxType = NSBoxCustom;
    left.borderWidth = right.borderWidth = 0;
    left.fillColor = rgba(10, 200, 30, 1);
    right.fillColor = rgba(222, 120, 40, 1);
    [window.contentView addSubview:left];
    [window.contentView addSubview:right];
    [window orderFront:nil];
    pump(200);
    _CRColorPickerView *picker = open_panel(rgba(53, 132, 228, 0.5), YES);
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    [panel setFrameOrigin:NSMakePoint(320, 0)];
    pump(200);
    ASSERT_TRUE(!picker.eyedropper.hidden);
    /* where the colours are: found on the screen, whatever a window manager did with the window */
    int gx = -1, gy = -1, ox = -1;
    NSSize size = [NSScreen mainScreen].frame.size;
    CRRender all = screen_part(0, 0, (int)(size.width * scale), (int)(size.height * scale));
    for (int y = 0; y < all.height && gx < 0; y += 4) {
        for (int x = 0; x < all.width && gx < 0; x += 4) {
            if (render_pixel(all, x, y) != 0x0AC81E) continue;
            gx = x + (int)(20 * scale);
            gy = y + (int)(16 * scale); /* (the panel may cover the lower part) */
        }
    }
    for (int x = gx; gx >= 0 && x < all.width && ox < 0; x++) {
        if (render_pixel(all, x, gy) == 0xDE7828) ox = x;
    }
    const char *folder = getenv("CR_TEST_SHOTS");
    if (folder) write_png(all, [NSString stringWithFormat:@"%s/colorpanel-%s-screen.png", folder, BACKEND]);
    render_free(all);
    ASSERT_TRUE(gx > 0 && ox > gx);

    user_points(gx, gy);
    click(picker, picker.eyedropper, 0.5, 0.5);
    pump(100);
    user_points(ox - 2, gy);
    int half = (int)(100 * scale);
    CRRender lens = screen_part(ox - 2 - half < 0 ? 0 : ox - 2 - half, gy - half < 0 ? 0 : gy - half, 2 * half, 2 * half);
    int middle = ox - 2 - half < 0 ? ox - 2 : half, row = gy - half < 0 ? gy : half;
    ASSERT_EQ(render_pixel(lens, middle, row), 0x0AC81E);
    /* four pixels to the right are the other colour, four cells of the lens */
    ASSERT_EQ(render_pixel(lens, middle + (int)(4 * 11 * scale) + 1, row + 1), 0xDE7828);
    ASSERT_EQ(render_pixel(lens, middle - (int)(3 * 11 * scale) + 1, row + 1), 0x0AC81E);
    if (folder) write_png(lens, [NSString stringWithFormat:@"%s/colorpanel-%s-eyedropper.png", folder, BACKEND]);
    render_free(lens);
    user_points(ox + 10, gy);
    user_clicks(1);
    ASSERT_COLOR(panel.color, 222, 120, 40, 0.5);
    ASSERT_EQ(g_target->count, 1);
    ASSERT_TRUE(panel.visible);

    /* Escape cancels only the eyedropper, and a click works again after it */
    click(picker, picker.eyedropper, 0.5, 0.5);
    pump(100);
    user_points(gx, gy);
    user_presses_escape();
    ASSERT_TRUE(panel.visible);
    ASSERT_EQ(g_target->count, 1);
    user_clicks(1);
    ASSERT_EQ(g_target->count, 1);
    click(picker, picker.eyedropper, 0.5, 0.5);
    pump(100);
    user_clicks(1);
    ASSERT_COLOR(panel.color, 10, 200, 30, 0.5);
    ASSERT_EQ(g_target->count, 2);

    /* it goes with the panel */
    click(picker, picker.eyedropper, 0.5, 0.5);
    pump(50);
    [panel close];
    user_clicks(1);
    ASSERT_EQ(g_target->count, 2);
    close_panel();
    [window close];
    g_user.close(g_user.display);
    g_user.display = NULL;
}

/* --- The desktop portal, as a service of the test on a bus of its own --- */

extern GDBusConnection *_cr_gtk_eyedropper_test_bus;
extern void _cr_gtk_eyedropper_reset(void);

static const char *kPortal =
    "<node><interface name='org.freedesktop.portal.Screenshot'>"
    "<method name='PickColor'><arg type='s' direction='in'/><arg type='a{sv}' direction='in'/>"
    "<arg type='o' direction='out'/></method>"
    "<property name='version' type='u' access='read'/></interface></node>";
static const char *kRequest = "<node><interface name='org.freedesktop.portal.Request'><method name='Close'/></interface></node>";

static struct {
    GDBusConnection *bus;
    guint version, response;
    BOOL ownPath;  /* the request has a path the program does not expect, as with old portals */
    BOOL silent;   /* the user has not picked yet */
    int picks, closes;
} g_service;

static void request_call(GDBusConnection *bus, const gchar *sender, const gchar *path, const gchar *interface,
                         const gchar *method, GVariant *parameters, GDBusMethodInvocation *invocation, gpointer data) {
    (void)bus; (void)sender; (void)path; (void)interface; (void)method; (void)parameters; (void)data;
    g_service.closes++;
    g_dbus_method_invocation_return_value(invocation, NULL);
}

static void portal_call(GDBusConnection *bus, const gchar *sender, const gchar *path, const gchar *interface,
                        const gchar *method, GVariant *parameters, GDBusMethodInvocation *invocation, gpointer data) {
    (void)path; (void)interface; (void)method; (void)data;
    static const GDBusInterfaceVTable vtable = { request_call, NULL, NULL, { 0 } };
    static int number;
    GVariant *options = g_variant_get_child_value(parameters, 1);
    const gchar *token = "";
    g_variant_lookup(options, "handle_token", "&s", &token);
    gchar *name = g_strdelimit(g_strdup(sender + 1), ".", '_');
    gchar *handle = g_service.ownPath ? g_strdup_printf("/org/freedesktop/portal/desktop/request/%d", ++number)
                                      : g_strdup_printf("/org/freedesktop/portal/desktop/request/%s/%s", name, token);
    g_service.picks++;
    GDBusNodeInfo *info = g_dbus_node_info_new_for_xml(kRequest, NULL);
    g_dbus_connection_register_object(bus, handle, info->interfaces[0], &vtable, NULL, NULL, NULL);
    g_dbus_node_info_unref(info);
    g_dbus_method_invocation_return_value(invocation, g_variant_new("(o)", handle));
    if (g_service.ownPath) cr_test_pump_steps(50, 1000); /* the program has the answer before the signal */
    if (!g_service.silent) {
        GVariantBuilder results;
        g_variant_builder_init(&results, G_VARIANT_TYPE_VARDICT);
        if (g_service.response == 0) g_variant_builder_add(&results, "{sv}", "color", g_variant_new("(ddd)", 1.0, 0.2, 0.6));
        g_dbus_connection_emit_signal(bus, sender, handle, "org.freedesktop.portal.Request", "Response",
                                      g_variant_new("(ua{sv})", g_service.response, &results), NULL);
    }
    g_free(handle);
    g_free(name);
    g_variant_unref(options);
}

static GVariant *portal_property(GDBusConnection *bus, const gchar *sender, const gchar *path, const gchar *interface,
                                 const gchar *property, GError **error, gpointer data) {
    (void)bus; (void)sender; (void)path; (void)interface; (void)property; (void)error; (void)data;
    return g_variant_new_uint32(g_service.version);
}

static GDBusConnection *connect_to(const char *address) {
    return g_dbus_connection_new_for_address_sync(address, G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT |
                                                  G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION, NULL, NULL, NULL);
}

static void test_eyedropper_of_the_desktop_portal(void) {
    gchar *daemon = g_find_program_in_path("dbus-daemon");
    if (!daemon) SKIP_TEST("no dbus-daemon");
    g_free(daemon);
    render_prepare_colours();
    gchar *oldWayland = g_strdup(g_getenv("WAYLAND_DISPLAY"));
    /* (not GTestDBus: it takes DISPLAY from the environment, which the programs started by later tests need) */
    GSubprocess *own = g_subprocess_new(G_SUBPROCESS_FLAGS_STDOUT_PIPE, NULL, "dbus-daemon", "--session", "--nofork",
                                        "--print-address", NULL);
    ASSERT_TRUE(own != NULL);
    GDataInputStream *output = g_data_input_stream_new(g_subprocess_get_stdout_pipe(own));
    gchar *address = g_data_input_stream_read_line(output, NULL, NULL, NULL);
    memset(&g_service, 0, sizeof(g_service));
    g_service.bus = address ? connect_to(address) : NULL;
    _cr_gtk_eyedropper_test_bus = address ? connect_to(address) : NULL;
    g_free(address);
    if (!g_service.bus || !_cr_gtk_eyedropper_test_bus) g_subprocess_force_exit(own);
    ASSERT_TRUE(g_service.bus && _cr_gtk_eyedropper_test_bus);
    g_setenv("WAYLAND_DISPLAY", "no-such-display", TRUE);

    /* no portal at all: no button */
    _cr_gtk_eyedropper_reset();
    _CRColorPickerView *picker = open_panel(rgba(53, 132, 228, 0.5), YES);
    cr_test_pump_steps(200, 1000); /* (the bus is a process of its own: the whole time, here and below) */
    ASSERT_TRUE(picker.eyedropper.hidden);

    static const GDBusInterfaceVTable vtable = { portal_call, portal_property, NULL, { 0 } };
    GDBusNodeInfo *info = g_dbus_node_info_new_for_xml(kPortal, NULL);
    g_dbus_connection_register_object(g_service.bus, "/org/freedesktop/portal/desktop", info->interfaces[0], &vtable, NULL,
                                      NULL, NULL);
    g_dbus_node_info_unref(info);
    GVariant *named = g_dbus_connection_call_sync(g_service.bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
                                                  "org.freedesktop.DBus", "RequestName",
                                                  g_variant_new("(su)", "org.freedesktop.portal.Desktop", 0), NULL,
                                                  G_DBUS_CALL_FLAGS_NONE, 2000, NULL, NULL);
    ASSERT_TRUE(named != NULL);
    g_variant_unref(named);

    /* one which cannot pick colours */
    g_service.version = 1;
    _cr_gtk_eyedropper_reset();
    picker = open_panel(rgba(53, 132, 228, 0.5), YES);
    cr_test_pump_steps(200, 1000);
    ASSERT_TRUE(picker.eyedropper.hidden);

    /* the button comes when the answer is there */
    g_service.version = 2;
    _cr_gtk_eyedropper_reset();
    picker = open_panel(rgba(53, 132, 228, 0.5), YES);
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    cr_test_pump_steps(200, 1000);
    ASSERT_TRUE(!picker.eyedropper.hidden);
    for (int ownPath = 0; ownPath < 2; ownPath++) {
        g_service.ownPath = ownPath != 0;
        panel.color = rgba(53, 132, 228, 0.5);
        click(picker, picker.eyedropper, 0.5, 0.5);
        cr_test_pump_steps(200, 1000);
        ASSERT_EQ(g_service.picks, ownPath + 1);
        ASSERT_COLOR(panel.color, 255, 51, 153, 0.5);
        ASSERT_EQ(g_target->count, ownPath + 1);
    }
    g_service.ownPath = NO;

    /* cancelled by the user */
    g_service.response = 1;
    click(picker, picker.eyedropper, 0.5, 0.5);
    cr_test_pump_steps(200, 1000);
    ASSERT_EQ(g_service.picks, 3);
    ASSERT_EQ(g_target->count, 2);

    /* the panel is closed meanwhile: so is the request */
    g_service.silent = YES;
    click(picker, picker.eyedropper, 0.5, 0.5);
    cr_test_pump_steps(100, 1000);
    ASSERT_EQ(g_service.picks, 4);
    ASSERT_EQ(g_service.closes, 0);
    [panel close];
    cr_test_pump_steps(200, 1000);
    ASSERT_EQ(g_service.closes, 1);
    close_panel();

    _cr_gtk_eyedropper_reset();
    if (oldWayland) g_setenv("WAYLAND_DISPLAY", oldWayland, TRUE);
    else g_unsetenv("WAYLAND_DISPLAY");
    g_dbus_connection_close_sync(g_service.bus, NULL, NULL);
    g_dbus_connection_close_sync(_cr_gtk_eyedropper_test_bus, NULL, NULL);
    g_object_unref(g_service.bus);
    g_clear_object(&_cr_gtk_eyedropper_test_bus);
    g_subprocess_force_exit(own);
    g_subprocess_wait(own, NULL, NULL);
    g_object_unref(output);
    g_object_unref(own);
    g_free(oldWayland);
}

/* The structures of _cr_x11.h are those of Xlib */
#if __has_include(<X11/Xutil.h>)
#include <X11/Xlib.h>
#include <X11/Xutil.h>

#define SAME(mine, field, theirs, name) \
    _Static_assert(offsetof(mine, field) == offsetof(theirs, name) && \
                   sizeof(((mine *)0)->field) == sizeof(((theirs *)0)->name), #theirs "." #name)
SAME(_CRXImage, data, XImage, data);
SAME(_CRXImage, byte_order, XImage, byte_order);
SAME(_CRXImage, bytes_per_line, XImage, bytes_per_line);
SAME(_CRXImage, bits_per_pixel, XImage, bits_per_pixel);
SAME(_CRXImage, red_mask, XImage, red_mask);
SAME(_CRXImage, blue_mask, XImage, blue_mask);
SAME(_CRXImage, f.destroy_image, XImage, f.destroy_image);
_Static_assert(sizeof(_CRXImage) == sizeof(XImage), "XImage");
SAME(_CRXSetWindowAttributes, background_pixmap, XSetWindowAttributes, background_pixmap);
SAME(_CRXSetWindowAttributes, event_mask, XSetWindowAttributes, event_mask);
SAME(_CRXSetWindowAttributes, override_redirect, XSetWindowAttributes, override_redirect);
SAME(_CRXSetWindowAttributes, cursor, XSetWindowAttributes, cursor);
_Static_assert(sizeof(_CRXSetWindowAttributes) == sizeof(XSetWindowAttributes), "XSetWindowAttributes");
_Static_assert(sizeof(_CRXColor) == sizeof(XColor), "XColor");
SAME(_CRXInputEvent, x_root, XMotionEvent, x_root);
SAME(_CRXInputEvent, x_root, XButtonEvent, x_root);
SAME(_CRXInputEvent, code, XButtonEvent, button);
SAME(_CRXInputEvent, code, XKeyEvent, keycode);
SAME(_CRXExposeEvent, x, XExposeEvent, x);
SAME(_CRXExposeEvent, height, XExposeEvent, height);
_Static_assert(sizeof(_CRXEvent) == sizeof(XEvent), "XEvent");
_Static_assert(_CRXKeyPress == KeyPress && _CRXButtonPress == ButtonPress && _CRXButtonRelease == ButtonRelease &&
               _CRXMotionNotify == MotionNotify && _CRXExpose == Expose, "event types");
_Static_assert(_CRXKeyPressMask == KeyPressMask && _CRXButtonPressMask == ButtonPressMask &&
               _CRXButtonReleaseMask == ButtonReleaseMask && _CRXPointerMotionMask == PointerMotionMask &&
               _CRXExposureMask == ExposureMask, "event masks");
_Static_assert(_CRXCWBackPixmap == CWBackPixmap && _CRXCWOverrideRedirect == CWOverrideRedirect &&
               _CRXCWEventMask == CWEventMask && _CRXCWCursor == CWCursor, "attribute masks");
_Static_assert(_CRXZPixmap == ZPixmap && _CRXInputOutput == InputOutput && _CRXGrabModeAsync == GrabModeAsync &&
               _CRXGrabSuccess == GrabSuccess, "constants");
#endif
#endif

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

static void write_png(CRRender r, NSString *path) {
    size_t row = (size_t)r.width * 3 + 1, size = row * (size_t)r.height;
    unsigned char *raw = calloc(size, 1);
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            unsigned p = render_pixel(r, x, y);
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
    unsigned char head[13] = { 0, 0, (unsigned char)(r.width >> 8), (unsigned char)r.width, 0, 0,
                               (unsigned char)(r.height >> 8), (unsigned char)r.height, 8, 2, 0, 0, 0 };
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

/* The window as it is on the screen where that can be read (Windows), else what is in it */
static CRRender picture_of(NSWindow *window) {
#ifdef _WIN32
    CRRender r = { 0, 0, NULL };
    HWND hwnd = _cr_win32_window_hwnd(window);
    RECT client;
    GetClientRect(hwnd, &client);
    r.width = client.right;
    r.height = client.bottom;
    r.pixels = calloc((size_t)r.width * (size_t)r.height, 4);
    BITMAPINFO info = { .bmiHeader = { .biSize = sizeof(BITMAPINFOHEADER), .biWidth = r.width, .biHeight = -r.height,
                                       .biPlanes = 1, .biBitCount = 32, .biCompression = BI_RGB } };
    void *bits = NULL;
    HDC dc = GetDC(hwnd), memory = CreateCompatibleDC(dc);
    HBITMAP bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, NULL, 0);
    HGDIOBJ old = SelectObject(memory, bitmap);
    BitBlt(memory, 0, 0, r.width, r.height, dc, 0, 0, SRCCOPY);
    GdiFlush();
    memcpy(r.pixels, bits, (size_t)r.width * (size_t)r.height * 4);
    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
    ReleaseDC(hwnd, dc);
    return r;
#else
    return render_view(window.contentView);
#endif
}

/* Writes a picture of the window with the pixels of the screen: also at another scale than 1 */
static void write_picture(NSWindow *window, NSString *name) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) return;
    CRRender r = { 0, 0, NULL };
#ifndef _WIN32
    CGFloat scale = window.backingScaleFactor;
    if (scale != 1 && user_arrives()) {
        NSRect f = window.frame;
        double top = [NSScreen mainScreen].frame.size.height - NSMaxY(f);
        r = screen_part((int)(f.origin.x * scale), (int)(top * scale), (int)(f.size.width * scale), (int)(f.size.height * scale));
        g_user.close(g_user.display);
    }
#endif
    if (!r.pixels) r = picture_of(window);
    write_png(r, [NSString stringWithFormat:@"%s/colorpanel-%s-%@.png", folder, BACKEND, name]);
    render_free(r);
}

/* A disabled well shows its colour half transparent, as AppKit's, also when it changes while it is shown */
static void test_a_disabled_well_is_dimmed(void) {
    close_panel();
    render_prepare_colours();
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 80)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSColorWell *opaque = [[NSColorWell alloc] initWithFrame:NSMakeRect(10, 20, 60, 30)];
    NSColorWell *half = [[NSColorWell alloc] initWithFrame:NSMakeRect(100, 20, 60, 30)];
    opaque.color = rgba(0, 0, 0, 1);
    half.color = rgba(255, 0, 0, 0.5);
    [window.contentView addSubview:opaque];
    [window.contentView addSubview:half];
    [window makeKeyAndOrderFront:nil];
    pump(100);
    unsigned black[3], red[3]; /* enabled, disabled, enabled again */
    for (int i = 0; i < 3; i++) {
        opaque.enabled = half.enabled = i != 1;
        pump(300); /* (themes fade between the states) */
        CRRender r = picture_of(window);
        black[i] = render_pixel(r, 40, r.height - 35) & 0xffffff;
        red[i] = render_pixel(r, 130, r.height - 35) & 0xffffff;
        const char *folder = getenv("CR_TEST_SHOTS");
        if (folder) write_png(r, [NSString stringWithFormat:@"%s/colorwell-%s-%d.png", folder, BACKEND, i]);
        render_free(r);
    }
    [window close];
    pump(20);
    ASSERT_EQ(black[0], 0);
    ASSERT_TRUE((black[1] & 0xff) > 90 && (black[1] & 0xff) < 150);
    ASSERT_EQ(black[2], black[0]);
    ASSERT_TRUE(((red[1] >> 8) & 0xff) > ((red[0] >> 8) & 0xff) + 20);
    ASSERT_EQ(red[2], red[0]);
}

static void test_pictures(void) {
    if (!getenv("CR_TEST_SHOTS")) SKIP_TEST("CR_TEST_SHOTS is not set");
    for (int dark = 0; dark < 2; dark++) {
        for (int alpha = 1; alpha >= 0; alpha--) {
            for (int tab = 0; tab < 2; tab++) {
                _CRColorPickerView *picker = open_panel(rgba(222, 120, 40, 1), alpha);
                [picker.window orderOut:nil]; /* (as the user has it: the theme is there before the panel) */
                NSApp.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
                [picker.window orderFront:nil];
                picker.selectedTab = tab;
                pump(50);
                if (tab) click(picker, picker.swatches, 5.5 / 9, 3.5 / 6);
                else enter(picker, picker.hexField, @"#3584E4", NO);
                if (alpha && !tab) enter(picker, picker.opacityField, @"80", NO);
                if (dark) [picker.numberMenu selectItemAtIndex:1];
                [NSApp sendAction:picker.numberMenu.action to:picker.numberMenu.target from:picker.numberMenu];
                [picker resetFocus];
                pump(300);
                write_picture(picker.window, [NSString stringWithFormat:@"%s-%s-%s", dark ? "dark" : "light",
                                                                        tab ? "basic" : "picker", alpha ? "alpha" : "opaque"]);
                if (dark || !alpha || tab) continue;
                for (int end = 0; end < 2; end++) { /* the handles at the ends of the bars, the ring in a corner */
                    click(picker, picker.square, end, end);
                    click(picker, picker.hueBar, 0.5, !end);
                    click(picker, picker.opacityBar, end, 0.5);
                    pump(100);
                    write_picture(picker.window, end ? @"handles-right" : @"handles-left");
                }
            }
        }
    }
    NSApp.appearance = nil;
    close_panel();
}

void run_color_panel_tests(void) {
    RUN_TEST(test_the_square_has_the_keyboard_when_the_panel_opens);
    RUN_TEST(test_rgb_and_hsb_convert_both_ways);
    RUN_TEST(test_a_grey_keeps_the_hue_from_before);
    RUN_TEST(test_hex_parser);
    RUN_TEST(test_number_parser);
    RUN_TEST(test_basic_colors);
    RUN_TEST(test_the_lens_magnifies_the_place_of_the_pointer);
    RUN_TEST(test_a_drag_sends_every_step_and_once_more_at_the_end);
    RUN_TEST(test_a_drag_sends_only_its_end_when_not_continuous);
    RUN_TEST(test_the_hue_marker_stays_when_the_color_turns_black);
    RUN_TEST(test_the_opacity_row_is_there_only_with_shows_alpha);
    RUN_TEST(test_fields_take_colors_and_refuse_nonsense);
    RUN_TEST(test_the_old_color_comes_back_with_its_opacity);
    RUN_TEST(test_basic_colors_tab);
    RUN_TEST(test_arrow_keys_move_the_markers);
    RUN_TEST(test_tab_goes_through_all_parts);
    RUN_TEST(test_escape_closes_the_panel_and_keeps_the_color);
    RUN_TEST(test_wells_share_the_panel);
    RUN_TEST(test_the_place_beside_a_rectangle);
    RUN_TEST(test_the_panel_opens_beside_the_well);
    RUN_TEST(test_a_disabled_well_is_dimmed);
    RUN_TEST(test_the_panel_outlives_the_window_of_the_well);
    RUN_TEST(test_the_square_shows_the_hue_and_the_marker);
    RUN_TEST(test_the_handles_are_whole_at_the_ends);
    RUN_TEST(test_the_hash_is_a_label_before_the_hex_field);
    RUN_TEST(test_eyedropper_takes_a_pixel_of_the_screen);
#ifndef _WIN32
    RUN_TEST(test_eyedropper_of_the_desktop_portal);
#endif
    RUN_TEST(test_pictures);
}
