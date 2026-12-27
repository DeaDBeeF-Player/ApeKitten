/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The dark mode of Windows while the program runs: the user changes the setting (a value of the registry, here one of a key
 * of the test's own) and the windows are told of it by WM_SETTINGCHANGE. Suite "win32_dark".
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import <Cocoa/Cocoa.h>
#import "../ApeKitten/AppKit/backend/_crb_theme.h"
#import "test_harness.h"
#import "win32/window_picture.h"
#include <dlgs.h>
#include <richedit.h>
#include <stdlib.h>

/* (a COM header brought along defines it as struct) */
#undef interface

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

#define PERSONALIZE L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"

/* --- The setting of the system --- */

static HKEY g_settings; /* what HKEY_CURRENT_USER is while a test runs */
static WCHAR g_settings_name[64];

static void write_setting(BOOL dark) {
    DWORD light = !dark;
    RegSetKeyValueW(g_settings, PERSONALIZE, L"AppsUseLightTheme", REG_DWORD, &light, sizeof(light));
}

static BOOL begin_settings(BOOL dark) {
    wsprintfW(g_settings_name, L"Software\\ApeKittenTests-%lu", (unsigned long)GetCurrentProcessId());
    if (RegCreateKeyExW(HKEY_CURRENT_USER, g_settings_name, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &g_settings, NULL)) return NO;
    write_setting(dark);
    if (RegOverridePredefKey(HKEY_CURRENT_USER, g_settings)) return NO;
    _crb_set_appearance(-1);
    _CRWin32ThemeChanged();
    return YES;
}

static void end_settings(void) {
    RegOverridePredefKey(HKEY_CURRENT_USER, NULL);
    RegCloseKey(g_settings);
    RegDeleteTreeW(HKEY_CURRENT_USER, g_settings_name);
    _crb_set_appearance(0); /* (as the other tests expect it) */
    _CRWin32ThemeChanged();
}

/* The user changes the setting: every window gets the message */
static void user_chooses(NSWindow *window, BOOL dark) {
    write_setting(dark);
    SendMessageW(_cr_win32_window_hwnd(window), WM_SETTINGCHANGE, 0, (LPARAM)L"ImmersiveColorSet");
    _CRPlatformPumpMainLoop(100);
}

/* --- Helpers --- */

static NSWindow *new_window(int width, int height) {
    [NSApplication sharedApplication];
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

static HWND native_of(NSView *view) {
    return _cr_win32_view([view _peer])->hwnd;
}

/* A pixel of a window on the screen, from its top left corner with the frame */
static COLORREF pixel(HWND hwnd, int x, int y) {
    HDC dc = GetWindowDC(hwnd);
    COLORREF c = GetPixel(dc, x, y);
    ReleaseDC(hwnd, dc);
    return c;
}

static BOOL near_colour(COLORREF c, CRThemeRGB want) {
    return c != CLR_INVALID && abs((int)GetRValue(c) - (int)(want.r * 255)) <= 2 &&
           abs((int)GetGValue(c) - (int)(want.g * 255)) <= 2 && abs((int)GetBValue(c) - (int)(want.b * 255)) <= 2;
}

/* --- Tests --- */

static void check_title_bar(void) {
    NSWindow *window = new_window(200, 100);
    [window orderFront:nil];
    _CRPlatformPumpMainLoop(50);
    _CRWin32Window *w = _cr_win32_window_peer(window);
    ASSERT_TRUE(!w->titleDark);
    user_chooses(window, YES);
    ASSERT_TRUE(_crb_theme()->dark);
    ASSERT_TRUE(w->titleDark);
    user_chooses(window, NO);
    ASSERT_TRUE(!_crb_theme()->dark);
    ASSERT_TRUE(!w->titleDark);
    [window orderOut:nil];
}

static void test_title_bar_follows_the_setting_at_once(void) {
    ASSERT_TRUE(begin_settings(NO));
    check_title_bar();
    end_settings();
}

static void check_search_field(void) {
    NSWindow *window = new_window(200, 100);
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(20, 40, 150, 24)];
    [window.contentView addSubview:search];
    [window orderFront:nil];
    _CRPlatformPumpMainLoop(100);
    HWND hwnd = native_of(search);
    ASSERT_TRUE(near_colour(pixel(hwnd, 0, 0), _crb_theme()->windowBackground));
    user_chooses(window, NO);
    ASSERT_TRUE(!_crb_theme()->dark);
    ASSERT_TRUE(near_colour(pixel(hwnd, 0, 0), _crb_theme()->windowBackground));
    user_chooses(window, YES);
    ASSERT_TRUE(_crb_theme()->dark);
    ASSERT_TRUE(near_colour(pixel(hwnd, 0, 0), _crb_theme()->windowBackground));
    [window orderOut:nil];
}

static void test_corners_of_a_search_field_follow_the_setting(void) {
    ASSERT_TRUE(begin_settings(YES));
    check_search_field();
    end_settings();
}

/* --- The native controls --- */

#define THEMES 32
static struct {
    HWND hwnd;
    WCHAR name[40]; /* "": the usual one */
} g_given[THEMES];
static int g_given_count;

static long record_theme(HWND hwnd, const WCHAR *name) {
    int i = 0;
    while (i < g_given_count && g_given[i].hwnd != hwnd) i++;
    if (i == THEMES) return 0;
    if (i == g_given_count) g_given_count++;
    g_given[i].hwnd = hwnd;
    wcsncpy(g_given[i].name, name ? name : L"", 39);
    return 0;
}

/* The look a window was given last, NULL: none */
static const char *given_look(HWND hwnd) {
    static char name[40];
    for (int i = 0; i < g_given_count; i++) {
        if (g_given[i].hwnd != hwnd) continue;
        WideCharToMultiByte(CP_UTF8, 0, g_given[i].name, -1, name, sizeof(name), NULL, NULL);
        return name;
    }
    return NULL;
}

static HWND list_of(NSView *combo) {
    COMBOBOXINFO info = { .cbSize = sizeof(info) };
    return GetComboBoxInfo(native_of(combo), &info) ? info.hwndList : NULL;
}

typedef struct {
    double light; /* the part of the pixels which are light */
    uint64_t hash;
} Look;

/* Of a part of a window, in pixels from its top left corner with the frame */
static Look look_of_part(HWND hwnd, RECT part) {
    int light = 0;
    Look look = { 0, 1469598103934665603ull };
    HDC dc = GetWindowDC(hwnd);
    for (int y = part.top; y < part.bottom; y++) {
        for (int x = part.left; x < part.right; x++) {
            COLORREF c = GetPixel(dc, x, y);
            light += (GetRValue(c) * 3 + GetGValue(c) * 6 + GetBValue(c)) / 10 > 160;
            look.hash = (look.hash ^ c) * 1099511628211ull;
        }
    }
    ReleaseDC(hwnd, dc);
    look.light = (double)light / ((part.right - part.left) * (part.bottom - part.top));
    return look;
}

static Look look_of(NSView *view) {
    HWND hwnd = native_of(view);
    RECT r;
    GetWindowRect(hwnd, &r);
    int width = r.right - r.left, height = r.bottom - r.top;
    int closed = (int)(view.frame.size.height * view.window.backingScaleFactor) + 8;
    if ([view isKindOfClass:[NSTabView class]] == NO && height > closed) height = closed; /* (not the list of a combo box) */
    return look_of_part(hwnd, (RECT){ 0, 0, width, height });
}

static void picture_of(HWND hwnd, const char *name) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (folder) write_hwnd_picture(hwnd, [NSString stringWithFormat:@"%s/%s.png", folder, name].UTF8String);
}

@interface CRDarkScene : NSObject {
@public
    NSWindow *window;
    NSButton *push, *check, *radio;
    NSPopUpButton *popup;
    NSComboBox *combo;
    NSSlider *slider;
    NSProgressIndicator *progress;
    NSTabView *tabs;
    NSTextField *field;
    int actions;
}
@end

@implementation CRDarkScene

- (void)act:(id)sender {
    (void)sender;
    actions++;
}

- (void)place:(NSView *)view y:(int)y width:(int)width height:(int)height {
    view.frame = NSMakeRect(20, y, width, height);
    [window.contentView addSubview:view];
}

- (instancetype)init {
    self = [super init];
    window = new_window(330, 330);
    push = [NSButton buttonWithTitle:@"Apply" target:self action:@selector(act:)];
    [self place:push y:290 width:90 height:24];
    check = [NSButton checkboxWithTitle:@"Repeat the whole list" target:self action:@selector(act:)];
    [self place:check y:265 width:200 height:20];
    radio = [NSButton radioButtonWithTitle:@"In this order" target:self action:@selector(act:)];
    [self place:radio y:240 width:200 height:20];
    popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [popup addItemsWithTitles:@[ @"First & last", @"Second" ]];
    [self place:popup y:210 width:160 height:24];
    combo = [[NSComboBox alloc] initWithFrame:NSZeroRect];
    [combo addItemsWithObjectValues:@[ @"44100", @"48000" ]];
    combo.stringValue = @"44100";
    [self place:combo y:180 width:160 height:24];
    slider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    slider.minValue = 0;
    slider.maxValue = 100;
    slider.doubleValue = 40;
    [self place:slider y:150 width:160 height:20];
    progress = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    progress.indeterminate = NO;
    progress.doubleValue = 30;
    [self place:progress y:125 width:160 height:20];
    field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.stringValue = @"Text";
    [self place:field y:90 width:160 height:24];
    tabs = [[NSTabView alloc] initWithFrame:NSZeroRect];
    for (NSString *label in @[ @"Sound", @"Network" ]) {
        NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:label];
        item.label = label;
        [tabs addTabViewItem:item];
    }
    [self place:tabs y:5 width:280 height:80];
    return self;
}

- (NSArray<NSView *> *)controls {
    return @[ push, check, radio, popup, combo, slider, progress, field, tabs ];
}

- (void)picture:(NSString *)name {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (folder) write_picture(window, [NSString stringWithFormat:@"%s/%@.png", folder, name].UTF8String);
}

@end

static void check_controls(void) {
    CRDarkScene *scene = [[CRDarkScene alloc] init];
    [scene->window orderFront:nil];
    _CRPlatformPumpMainLoop(200);
    [scene picture:@"controls-light"];
    NSArray<NSView *> *controls = [scene controls];
    uint64_t before[16];
    for (NSUInteger i = 0; i < controls.count; i++) before[i] = look_of(controls[i]).hash;
    ASSERT_EQ(g_given_count, 0); /* (the light look is the system's) */

    user_chooses(scene->window, YES);
    _CRPlatformPumpMainLoop(200);
    [scene picture:@"controls-dark"];
    int wrong = 0;
    for (NSView *view in controls) {
        double light = look_of(view).light;
        /* the texts and marks are light, and nothing else; but these have to be there */
        BOOL text = view == scene->push || view == scene->check || view == scene->radio || view == scene->popup;
        if (light < 0.25 && (!text || light > 0.005)) continue;
        fprintf(stderr, "  %s: %.3f of it is light\n", NSStringFromClass([view class]).UTF8String, light);
        wrong++;
    }
    ASSERT_EQ(wrong, 0);
    ASSERT_STR_EQ(given_look(list_of(scene->popup)), "DarkMode_Explorer");
    ASSERT_STR_EQ(given_look(list_of(scene->combo)), "DarkMode_Explorer");

    user_chooses(scene->window, NO);
    _CRPlatformPumpMainLoop(200);
    [scene picture:@"controls-light-again"];
    for (NSUInteger i = 0; i < controls.count; i++) {
        if (look_of(controls[i]).hash == before[i]) continue;
        fprintf(stderr, "  %s is not as it was\n", NSStringFromClass([controls[i] class]).UTF8String);
        wrong++;
    }
    ASSERT_EQ(wrong, 0);
    ASSERT_STR_EQ(given_look(list_of(scene->popup)), "");
    [scene->window orderOut:nil];
}

static void test_native_controls_follow_the_setting(void) {
    ASSERT_TRUE(begin_settings(NO));
    long (*system)(HWND, const WCHAR *) = _cr_win32_set_window_theme;
    _cr_win32_set_window_theme = record_theme;
    g_given_count = 0;
    check_controls();
    _cr_win32_set_window_theme = system;
    end_settings();
}

/* A click works as in the light theme, and shows */
static void check_clicks(void) {
    CRDarkScene *scene = [[CRDarkScene alloc] init];
    [scene->window orderFront:nil];
    _CRPlatformPumpMainLoop(200);
    HWND box = native_of(scene->check);
    uint64_t off = look_of(scene->check).hash;
    for (int i = 0; i < 2; i++) {
        PostMessageW(box, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(5, 8));
        PostMessageW(box, WM_LBUTTONUP, 0, MAKELPARAM(5, 8));
        _CRPlatformPumpMainLoop(100);
        ASSERT_EQ(scene->check.state, i ? NSControlStateValueOff : NSControlStateValueOn);
        ASSERT_EQ(scene->actions, i + 1);
        SetFocus(NULL);
        PostMessageW(box, WM_MOUSELEAVE, 0, 0);
        _CRPlatformPumpMainLoop(100);
        ASSERT_TRUE((look_of(scene->check).hash == off) == (i == 1));
    }
    uint64_t low = look_of(scene->slider).hash, first = look_of(scene->popup).hash;
    scene->slider.doubleValue = 90;
    [scene->popup selectItemAtIndex:1];
    scene->push.enabled = NO;
    scene->check.allowsMixedState = YES;
    scene->check.state = NSControlStateValueMixed;
    scene->radio.state = NSControlStateValueOn;
    _CRPlatformPumpMainLoop(100);
    ASSERT_TRUE(look_of(scene->slider).hash != low);
    ASSERT_TRUE(look_of(scene->popup).hash != first);
    [scene picture:@"controls-dark-states"];
    [scene->window orderOut:nil];
}

static void test_dark_controls_show_what_happens(void) {
    ASSERT_TRUE(begin_settings(YES));
    check_clicks();
    end_settings();
}

/* --- A high contrast scheme goes first --- */

static int contrast_is_on(void) {
    return 1;
}

static void check_contrast(void) {
    CRDarkScene *scene = [[CRDarkScene alloc] init];
    [scene->window orderFront:nil];
    _CRPlatformPumpMainLoop(100);
    ASSERT_TRUE(_crb_theme()->dark); /* (the colours of the scheme are) */
    ASSERT_TRUE(!_cr_win32_dark_controls());
    ASSERT_EQ(g_given_count, 0);
    for (NSView *view in [scene controls]) ASSERT_TRUE(!((_CRWin32Control *)_cr_win32_view([view _peer]))->dark);
    [scene->window orderOut:nil];
}

static void test_high_contrast_keeps_the_controls_of_the_system(void) {
    ASSERT_TRUE(begin_settings(YES));
    int (*system)(void) = _cr_system_high_contrast;
    long (*themes)(HWND, const WCHAR *) = _cr_win32_set_window_theme;
    int index = COLOR_BTNFACE;
    COLORREF face = GetSysColor(index), black = 0;
    _cr_win32_set_window_theme = record_theme;
    _cr_system_high_contrast = contrast_is_on;
    SetSysColors(1, &index, &black);
    _CRWin32ThemeChanged();
    g_given_count = 0; /* (windows of the tests before get the usual look back) */
    check_contrast();
    SetSysColors(1, &index, &face);
    _cr_system_high_contrast = system;
    _cr_win32_set_window_theme = themes;
    end_settings();
}

/* --- Text views --- */

static COLORREF colour_at(HWND edit, LONG at) {
    CHARRANGE range = { at, at + 1 };
    CHARFORMATW format = { .cbSize = sizeof(format) };
    SendMessageW(edit, EM_EXSETSEL, 0, (LPARAM)&range);
    SendMessageW(edit, EM_GETCHARFORMAT, SCF_SELECTION, (LPARAM)&format);
    return format.crTextColor;
}

static void check_text_view(void) {
    NSWindow *window = new_window(300, 100);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 300, 100);
    NSTextView *text = scroll.documentView;
    text.textColor = NSColor.textColor;
    text.backgroundColor = NSColor.textBackgroundColor;
    [window.contentView addSubview:scroll];
    [window orderFront:nil];
    text.string = @"abcd";
    NSDictionary *red = @{ NSForegroundColorAttributeName : [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1] };
    NSDictionary *usual = @{ NSForegroundColorAttributeName : NSColor.controlTextColor };
    [text.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:@"efgh" attributes:red]];
    [text.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:@"ijkl" attributes:usual]];
    _CRPlatformPumpMainLoop(100);
    HWND edit = native_of(text);
    ASSERT_TRUE(near_colour(colour_at(edit, 1), _crb_theme()->viewForeground));
    user_chooses(window, YES);
    ASSERT_TRUE(_crb_theme()->dark);
    double light = look_of(text).light; /* (it paints itself: the text is there) */
    ASSERT_TRUE(light > 0.001 && light < 0.3);
    ASSERT_TRUE(near_colour(colour_at(edit, 1), _crb_theme()->viewForeground));
    ASSERT_EQ(colour_at(edit, 5), RGB(255, 0, 0));
    ASSERT_TRUE(GetRValue(colour_at(edit, 9)) > 200);
    ASSERT_STR_EQ(text.string.UTF8String, "abcdefghijkl");
    [window orderOut:nil];
}

static void test_text_views_follow_the_setting(void) {
    ASSERT_TRUE(begin_settings(NO));
    check_text_view();
    end_settings();
}

@interface NSTextView (CRDarkTests)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

static HWND undo_text(NSTextView **view, NSWindow **window, NSString *string) {
    *window = new_window(300, 100);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 300, 100);
    NSTextView *text = *view = scroll.documentView;
    text.allowsUndo = YES;
    text.textColor = NSColor.textColor;
    [(*window).contentView addSubview:scroll];
    [*window makeKeyAndOrderFront:nil];
    text.string = string;
    [*window makeFirstResponder:text];
    text.selectedRange = NSMakeRange(string.length, 0);
    _CRPlatformPumpMainLoop(100);
    return native_of(text);
}

/* The colours of the text change with the theme, but that is nothing the user did to the text */
static void check_undo_steps(void) {
    NSTextView *text;
    NSWindow *window;
    HWND edit = undo_text(&text, &window, @"a");
    NSMenuItem *undo = [[NSMenuItem alloc] initWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@""];
    NSMenuItem *redo = [[NSMenuItem alloc] initWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@""];
    user_chooses(window, YES);
    ASSERT_TRUE(![text validateMenuItem:undo]); /* no step of its own */
    PostMessageW(edit, WM_CHAR, 'b', 0);
    _CRPlatformPumpMainLoop(50);
    ASSERT_STR_EQ(text.string.UTF8String, "ab");
    user_chooses(window, NO);
    ASSERT_TRUE(near_colour(colour_at(edit, 0), _crb_theme()->viewForeground));
    ASSERT_TRUE([text validateMenuItem:undo]);
    [text performSelector:@selector(undo:) withObject:nil];
    ASSERT_STR_EQ(text.string.UTF8String, "a");
    ASSERT_TRUE(![text validateMenuItem:undo]);
    /* nor is what was undone lost */
    user_chooses(window, YES);
    ASSERT_TRUE([text validateMenuItem:redo]);
    [text performSelector:@selector(redo:) withObject:nil];
    ASSERT_STR_EQ(text.string.UTF8String, "ab");
    ASSERT_TRUE(near_colour(colour_at(edit, 0), _crb_theme()->viewForeground));
    ASSERT_TRUE(near_colour(colour_at(edit, 1), _crb_theme()->viewForeground));
    [window orderOut:nil];
}

static void test_a_new_theme_is_no_undo_step(void) {
    ASSERT_TRUE(begin_settings(NO));
    check_undo_steps();
    end_settings();
}

/* The control keeps a text which was deleted with the colour it had */
static void check_undone_colour(void) {
    NSTextView *text;
    NSWindow *window;
    HWND edit = undo_text(&text, &window, @"abcd");
    CHARRANGE middle = { 1, 3 };
    SendMessageW(edit, EM_EXSETSEL, 0, (LPARAM)&middle);
    SendMessageW(edit, EM_REPLACESEL, TRUE, (LPARAM)L"");
    ASSERT_STR_EQ(text.string.UTF8String, "ad");
    user_chooses(window, YES);
    [text performSelector:@selector(undo:) withObject:nil];
    ASSERT_STR_EQ(text.string.UTF8String, "abcd");
    ASSERT_TRUE(near_colour(colour_at(edit, 1), _crb_theme()->viewForeground));
    [window orderOut:nil];
}

static void test_undone_text_has_the_colour_of_the_theme(void) {
    ASSERT_TRUE(begin_settings(NO));
    check_undone_colour();
    end_settings();
}

/* The same for a font and a colour which the program sets */
static LONG height_at(HWND edit, LONG at) {
    CHARRANGE range = { at, at + 1 };
    CHARFORMATW format = { .cbSize = sizeof(format) };
    SendMessageW(edit, EM_EXSETSEL, 0, (LPARAM)&range);
    SendMessageW(edit, EM_GETCHARFORMAT, SCF_SELECTION, (LPARAM)&format);
    return format.yHeight;
}

static void set_format(NSTextView *text, BOOL font) {
    if (font) text.font = [NSFont systemFontOfSize:24];
    else text.textColor = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
}

static BOOL has_format(HWND edit, LONG at, BOOL font) {
    return font ? height_at(edit, at) > 300 : colour_at(edit, at) == RGB(255, 0, 0); /* (12 points are 180 or 240) */
}

static BOOL can_do(NSTextView *text, SEL action) {
    return [text validateMenuItem:[[NSMenuItem alloc] initWithTitle:@"x" action:action keyEquivalent:@""]];
}

static void type_word(HWND edit) {
    for (const char *c = "bcd"; *c; c++) PostMessageW(edit, WM_CHAR, (WPARAM)*c, 0);
    _CRPlatformPumpMainLoop(50);
}

static void check_undo_after_format(BOOL font) {
    NSTextView *text;
    NSWindow *window;
    HWND edit = undo_text(&text, &window, @"a");
    ASSERT_TRUE(!has_format(edit, 0, font));
    text.selectedRange = NSMakeRange(1, 0);
    type_word(edit);
    ASSERT_STR_EQ(text.string.UTF8String, "abcd");
    set_format(text, font);
    [text performSelector:@selector(undo:) withObject:nil];
    ASSERT_STR_EQ(text.string.UTF8String, "a");
    ASSERT_TRUE(!can_do(text, @selector(undo:)));
    ASSERT_TRUE(has_format(edit, 0, font));
    [text performSelector:@selector(redo:) withObject:nil];
    ASSERT_STR_EQ(text.string.UTF8String, "abcd");
    ASSERT_TRUE(has_format(edit, 0, font));
    ASSERT_TRUE(has_format(edit, 2, font));
    [window orderOut:nil];
}

static void check_redo_after_format(BOOL font) {
    NSTextView *text;
    NSWindow *window;
    HWND edit = undo_text(&text, &window, @"a");
    type_word(edit);
    [text performSelector:@selector(undo:) withObject:nil];
    ASSERT_STR_EQ(text.string.UTF8String, "a");
    set_format(text, font);
    ASSERT_TRUE(!can_do(text, @selector(undo:)));
    ASSERT_TRUE(can_do(text, @selector(redo:)));
    [text performSelector:@selector(redo:) withObject:nil];
    ASSERT_STR_EQ(text.string.UTF8String, "abcd");
    ASSERT_TRUE(has_format(edit, 0, font));
    /* as in AppKit, what was not in the text at that time has its old look */
    ASSERT_TRUE(!has_format(edit, 2, font));
    [window orderOut:nil];
}

static void test_undo_after_a_new_font_takes_back_the_typing(void) { check_undo_after_format(YES); }
static void test_undo_after_a_new_text_colour_takes_back_the_typing(void) { check_undo_after_format(NO); }
static void test_redo_is_kept_with_a_new_font(void) { check_redo_after_format(YES); }
static void test_redo_is_kept_with_a_new_text_colour(void) { check_redo_after_format(NO); }

/* Nor does it turn undo on */
static void test_a_new_format_does_not_turn_undo_on(void) {
    NSTextView *text;
    NSWindow *window;
    HWND edit = undo_text(&text, &window, @"a");
    text.allowsUndo = NO;
    set_format(text, YES);
    set_format(text, NO);
    type_word(edit);
    ASSERT_STR_EQ(text.string.UTF8String, "abcd");
    ASSERT_TRUE(!can_do(text, @selector(undo:)));
    text.allowsUndo = YES;
    type_word(edit);
    ASSERT_STR_EQ(text.string.UTF8String, "abcdbcd");
    [text performSelector:@selector(undo:) withObject:nil];
    ASSERT_STR_EQ(text.string.UTF8String, "abcd");
    [window orderOut:nil];
}

/* --- Scroll bars --- */

static HWND g_bar;

static WINBOOL CALLBACK find_bar(HWND hwnd, LPARAM unused) {
    (void)unused;
    WCHAR name[32];
    GetClassNameW(hwnd, name, 32);
    if (_wcsicmp(name, L"SCROLLBAR") == 0 && (GetWindowLongW(hwnd, GWL_STYLE) & SBS_VERT)) g_bar = hwnd;
    return TRUE;
}

/* The looks of the scroll bar of a scroll view, of a text view and of the text in the About panel are all this one */
static BOOL scrollers_have(NSTextView *text, const char *name) {
    HWND credits = GetDlgItem(FindWindowW(CR_ABOUT_WINDOW_CLASS, NULL), CRAboutCreditsID);
    HWND all[] = { g_bar, native_of(text), credits };
    BOOL good = YES;
    for (int i = 0; i < 3; i++) {
        const char *look = given_look(all[i]);
        if (all[i] && look && strcmp(look, name) == 0) continue;
        fprintf(stderr, "  %d: '%s', not '%s'\n", i, look ? look : "(none given)", name);
        good = NO;
    }
    return good;
}

static void check_scrollers(void) {
    NSWindow *window = new_window(300, 200);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 100, 300, 100)];
    scroll.hasVerticalScroller = YES;
    scroll.documentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 1000)];
    NSScrollView *texts = [NSTextView scrollableTextView];
    texts.frame = NSMakeRect(0, 0, 300, 100);
    [window.contentView addSubview:scroll];
    [window.contentView addSubview:texts];
    [window orderFront:nil];
    NSAttributedString *credits = [[NSAttributedString alloc] initWithString:@"Somebody" attributes:@{}];
    [NSApp orderFrontStandardAboutPanelWithOptions:@{ @"Credits" : credits }];
    _CRPlatformPumpMainLoop(100);
    g_bar = NULL;
    EnumChildWindows(_cr_win32_window_hwnd(window), find_bar, 0);

    ASSERT_TRUE(scrollers_have(texts.documentView, "Explorer"));
    user_chooses(window, YES);
    ASSERT_TRUE(scrollers_have(texts.documentView, "DarkMode_Explorer"));
    user_chooses(window, NO);
    ASSERT_TRUE(scrollers_have(texts.documentView, "Explorer"));
    _cr_system_high_contrast = contrast_is_on;
    _CRWin32ThemeChanged();
    ASSERT_TRUE(scrollers_have(texts.documentView, ""));
    [window orderOut:nil];
}

static void test_scroll_bars_have_the_look_of_the_explorer(void) {
    ASSERT_TRUE(begin_settings(NO));
    int (*contrast)(void) = _cr_system_high_contrast;
    long (*themes)(HWND, const WCHAR *) = _cr_win32_set_window_theme;
    _cr_win32_set_window_theme = record_theme;
    g_given_count = 0;
    check_scrollers();
    HWND about = FindWindowW(CR_ABOUT_WINDOW_CLASS, NULL);
    if (about) SendMessageW(about, WM_CLOSE, 0, 0);
    _cr_system_high_contrast = contrast;
    _cr_win32_set_window_theme = themes;
    end_settings();
}

/* --- The About panel --- */

/* The rows of a line of the panel over all its width: above the credits, or below them */
static Look line_look(HWND panel, BOOL below) {
    RECT outer, credits, client;
    GetWindowRect(panel, &outer);
    GetClientRect(panel, &client);
    MapWindowPoints(panel, NULL, (POINT *)&client, 2);
    GetWindowRect(GetDlgItem(panel, CRAboutCreditsID), &credits);
    int height = MulDiv(2, (int)GetDpiForWindow(panel), 96);
    int top = below ? credits.bottom : credits.top - height;
    RECT rows = { client.left - outer.left, top - outer.top, client.right - outer.left, top - outer.top + height };
    return look_of_part(panel, rows);
}

static void check_about_lines(void) {
    NSWindow *window = new_window(200, 100);
    [window orderFront:nil];
    NSAttributedString *credits = [[NSAttributedString alloc] initWithString:@"Somebody" attributes:@{}];
    [NSApp orderFrontStandardAboutPanelWithOptions:@{ @"ApplicationName" : @"Example", @"ApplicationVersion" : @"1.0",
                                                      @"Credits" : credits, @"Copyright" : @"Copyright © 2000 Example" }];
    _CRPlatformPumpMainLoop(200);
    HWND panel = FindWindowW(CR_ABOUT_WINDOW_CLASS, NULL);
    picture_of(panel, "about-light");
    Look light[] = { line_look(panel, NO), line_look(panel, YES) };
    ASSERT_TRUE(light[0].light > 0.4 && light[1].light > 0.4);
    user_chooses(window, YES);
    picture_of(panel, "about-dark");
    COLORREF background = pixel(panel, 20, 60);
    ASSERT_TRUE(near_colour(background, _crb_theme()->windowBackground));
    RECT outer, credit;
    GetWindowRect(panel, &outer);
    GetWindowRect(GetDlgItem(panel, CRAboutCreditsID), &credit);
    int above = credit.top - outer.top - MulDiv(2, (int)GetDpiForWindow(panel), 96), below = credit.bottom - outer.top;
    for (int i = 0; i < 2; i++) {
        ASSERT_TRUE(line_look(panel, i).light == 0);
        ASSERT_TRUE(GetRValue(pixel(panel, 40, i ? below : above)) > GetRValue(background) + 15); /* there is a line */
    }
    user_chooses(window, NO);
    for (int i = 0; i < 2; i++) ASSERT_TRUE(line_look(panel, i).hash == light[i].hash);
    /* a high contrast scheme goes first */
    write_setting(YES);
    _cr_system_high_contrast = contrast_is_on;
    _CRWin32ThemeChanged();
    _CRPlatformPumpMainLoop(100);
    for (int i = 0; i < 2; i++) ASSERT_TRUE(line_look(panel, i).hash == light[i].hash);
    [window orderOut:nil];
}

static void test_lines_of_the_about_panel_follow_the_setting(void) {
    ASSERT_TRUE(begin_settings(NO));
    int (*contrast)(void) = _cr_system_high_contrast;
    check_about_lines();
    HWND about = FindWindowW(CR_ABOUT_WINDOW_CLASS, NULL);
    if (about) SendMessageW(about, WM_CLOSE, 0, 0);
    _cr_system_high_contrast = contrast;
    end_settings();
}

/* --- The find dialog --- */

/* What the dialog shows below its title bar, without the caret */
static Look dialog_look(HWND dialog) {
    RECT outer, client;
    SetFocus(NULL);
    _CRPlatformPumpMainLoop(200);
    GetWindowRect(dialog, &outer);
    GetClientRect(dialog, &client);
    MapWindowPoints(dialog, NULL, (POINT *)&client, 2);
    OffsetRect(&client, -outer.left, -outer.top);
    return look_of_part(dialog, client);
}

static Look control_look(HWND control) {
    RECT r;
    GetWindowRect(control, &r);
    OffsetRect(&r, -r.left, -r.top);
    return look_of_part(control, r);
}

static int g_light_parts;

/* Texts and marks are light, and nothing else */
static WINBOOL CALLBACK count_light_part(HWND control, LPARAM unused) {
    (void)unused;
    if (!IsWindowVisible(control)) return TRUE;
    double light = control_look(control).light;
    if (light > 0.005 && light < 0.25) return TRUE;
    WCHAR name[32], title[64];
    GetClassNameW(control, name, 32);
    GetWindowTextW(control, title, 64);
    fprintf(stderr, "  %ls '%ls': %.3f of it is light\n", name, title, light);
    g_light_parts++;
    return TRUE;
}

static int light_parts(HWND dialog) {
    g_light_parts = 0;
    EnumChildWindows(dialog, count_light_part, 0);
    return g_light_parts;
}

static HWND open_find_dialog(NSWindow **window, NSTextView **view) {
    *window = new_window(300, 100);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 300, 100);
    NSTextView *text = *view = scroll.documentView;
    text.usesFindPanel = YES;
    [(*window).contentView addSubview:scroll];
    [*window makeKeyAndOrderFront:nil];
    text.string = @"one two One two";
    text.selectedRange = NSMakeRange(0, 3);
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Find" action:@selector(performFindPanelAction:) keyEquivalent:@""];
    item.tag = 7; /* use the selection */
    [text performFindPanelAction:item];
    item.tag = 1;
    [text performFindPanelAction:item];
    _CRPlatformPumpMainLoop(200);
    HWND dialog = GetActiveWindow();
    return dialog && GetWindow(dialog, GW_OWNER) == _cr_win32_window_hwnd(*window) ? dialog : NULL;
}

static void click(HWND control) {
    PostMessageW(control, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(5, 8));
    PostMessageW(control, WM_LBUTTONUP, 0, MAKELPARAM(5, 8));
    _CRPlatformPumpMainLoop(100);
}

static void check_find_dialog(void) {
    NSWindow *window;
    NSTextView *text;
    HWND dialog = open_find_dialog(&window, &text);
    ASSERT_TRUE(dialog != NULL);
    Look light = dialog_look(dialog);
    picture_of(dialog, "find-light");
    user_chooses(window, YES);
    Look dark = dialog_look(dialog);
    picture_of(dialog, "find-dark");
    ASSERT_TRUE(dark.light < 0.15);
    ASSERT_EQ(light_parts(dialog), 0);

    /* the controls work, and show what they are */
    HWND box = GetDlgItem(dialog, chx2);
    ASSERT_TRUE(box != NULL);
    click(box);
    ASSERT_EQ(SendMessageW(box, BM_GETCHECK, 0, 0), BST_CHECKED);
    ASSERT_TRUE(dialog_look(dialog).hash != dark.hash);
    picture_of(dialog, "find-dark-checked");
    click(box);
    ASSERT_EQ(SendMessageW(box, BM_GETCHECK, 0, 0), BST_UNCHECKED);
    ASSERT_TRUE(dialog_look(dialog).hash == dark.hash);
    text.selectedRange = NSMakeRange(3, 0);
    PostMessageW(dialog, WM_COMMAND, IDOK, 0); /* Find Next */
    _CRPlatformPumpMainLoop(100);
    ASSERT_EQ(text.selectedRange.location, 8);
    SetWindowTextW(GetDlgItem(dialog, edt1), L""); /* nothing to look for */
    ASSERT_TRUE(dialog_look(dialog).light < 0.15);
    picture_of(dialog, "find-dark-empty");
    SetWindowTextW(GetDlgItem(dialog, edt1), L"one");

    user_chooses(window, NO);
    ASSERT_TRUE(dialog_look(dialog).hash == light.hash);
    /* a high contrast scheme goes first */
    write_setting(YES);
    _cr_system_high_contrast = contrast_is_on;
    _CRWin32ThemeChanged();
    ASSERT_TRUE(dialog_look(dialog).hash == light.hash);
    PostMessageW(dialog, WM_COMMAND, IDCANCEL, 0);
    _CRPlatformPumpMainLoop(100);
    ASSERT_TRUE(!IsWindow(dialog));
    [window orderOut:nil];
}

static void test_find_dialog_follows_the_setting(void) {
    ASSERT_TRUE(begin_settings(NO));
    int (*contrast)(void) = _cr_system_high_contrast;
    check_find_dialog();
    _cr_system_high_contrast = contrast;
    end_settings();
}

/* It is dark at once when it opens in the dark theme */
static void check_find_dialog_opened_dark(void) {
    NSWindow *window;
    NSTextView *text;
    HWND dialog = open_find_dialog(&window, &text);
    ASSERT_TRUE(dialog != NULL);
    ASSERT_TRUE(dialog_look(dialog).light < 0.15);
    ASSERT_EQ(light_parts(dialog), 0);
    [window close]; /* its owner */
    _CRPlatformPumpMainLoop(100);
    user_chooses(new_window(100, 100), NO); /* nothing of it is left */
}

static void test_find_dialog_opens_dark(void) {
    ASSERT_TRUE(begin_settings(YES));
    check_find_dialog_opened_dark();
    end_settings();
}

void run_win32_dark_tests(void) {
    printf("Win32 dark mode tests\n");
    RUN_TEST(test_title_bar_follows_the_setting_at_once);
    RUN_TEST(test_corners_of_a_search_field_follow_the_setting);
    RUN_TEST(test_native_controls_follow_the_setting);
    RUN_TEST(test_dark_controls_show_what_happens);
    RUN_TEST(test_high_contrast_keeps_the_controls_of_the_system);
    RUN_TEST(test_text_views_follow_the_setting);
    RUN_TEST(test_a_new_theme_is_no_undo_step);
    RUN_TEST(test_undone_text_has_the_colour_of_the_theme);
    RUN_TEST(test_undo_after_a_new_font_takes_back_the_typing);
    RUN_TEST(test_undo_after_a_new_text_colour_takes_back_the_typing);
    RUN_TEST(test_redo_is_kept_with_a_new_font);
    RUN_TEST(test_redo_is_kept_with_a_new_text_colour);
    RUN_TEST(test_a_new_format_does_not_turn_undo_on);
    RUN_TEST(test_scroll_bars_have_the_look_of_the_explorer);
    RUN_TEST(test_lines_of_the_about_panel_follow_the_setting);
    RUN_TEST(test_find_dialog_follows_the_setting);
    RUN_TEST(test_find_dialog_opens_dark);
}

#endif /* _WIN32 */
