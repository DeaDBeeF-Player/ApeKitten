/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The controls of the Win32 backend: their values, the actions they send for messages posted to their native controls
 * (or to the window, for those which have none), their sizes and what they draw.
 */
#ifdef _WIN32

#import <QuartzCore/QuartzCore.h>
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "../ApeKitten/AppKit/win32/_cr_accessible_name.h"
#import "../ApeKitten/AppKit/_CRViewLayout.h"
#import "../ApeKitten/AppKit/backend/_crb_theme.h"
#import "win32/accessible_names.h"
#import "win32/test_png.h"
#import "test_harness.h"
#include <stdlib.h>

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

/* The Edit menu's actions, which a field takes through the responder chain */
@interface NSTextField (CRTestEdit)
- (void)selectAll:(id)sender;
- (void)delete:(id)sender;
@end

static void pump(void) {
    _CRPlatformPumpMainLoop(30);
}

/* --- The target of the actions --- */

@interface CRActionTarget : NSObject <NSTextFieldDelegate> {
@public
    int actions, changes, ends;
    id sender;
}
@end

@implementation CRActionTarget
- (void)act:(id)from {
    actions++;
    sender = from;
}
- (void)controlTextDidChange:(NSNotification *)note { changes++; }
- (void)controlTextDidEndEditing:(NSNotification *)note { ends++; }
@end

/* --- A window with controls --- */

static NSWindow *new_window(int width, int height) {
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, width, height)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    return window;
}

/* Adds a control at a place from the bottom left */
static void place(NSWindow *window, NSView *view, int x, int y, int width, int height) {
    view.frame = NSMakeRect(x, y, width, height);
    [window.contentView addSubview:view];
}

static _CRWin32View *peer_of(NSView *view) {
    return _cr_win32_view([view _peer]);
}

static HWND native_of(NSView *view) {
    return peer_of(view)->hwnd;
}

static void click_native(HWND hwnd) {
    RECT r;
    GetClientRect(hwnd, &r);
    LPARAM at = MAKELPARAM(r.right / 2, r.bottom / 2);
    PostMessageW(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, at);
    PostMessageW(hwnd, WM_LBUTTONUP, 0, at);
    pump();
}

static void hold(int virtualKey) {
    BYTE state[256] = { 0 };
    if (virtualKey) state[virtualKey] = 0x80;
    SetKeyboardState(state);
}

static void key(HWND hwnd, int virtualKey) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW((UINT)virtualKey, MAPVK_VK_TO_VSC) << 16);
    PostMessageW(hwnd, WM_KEYDOWN, (WPARAM)virtualKey, lparam);
    PostMessageW(hwnd, WM_KEYUP, (WPARAM)virtualKey, lparam | (LPARAM)0xC0000000);
    pump();
}

static void type(HWND hwnd, const WCHAR *text) {
    for (; *text; text++) PostMessageW(hwnd, WM_CHAR, (WPARAM)*text, 1);
    pump();
}

/* The view is the window's first responder and its native control has the keyboard. The latter only while the system
   has the window active, which it may end at any time (another application comes forward): the control gets the
   keyboard when the window is activated again. */
static BOOL has_keyboard(NSWindow *window, NSView *view) {
    return window.firstResponder == view && (!_cr_win32_window_peer(window)->active || GetFocus() == native_of(view));
}

/* The back buffer's pixel at a point of the window, from its top left */
static uint32_t top_px(CGImageRef image, NSWindow *window, double x, double y) {
    double scale = window.backingScaleFactor;
    return image_px(image, (int)(x * scale), (int)(y * scale));
}

/* The frame of a view's peer from the top left of the window, in points */
static NSRect peer_frame(NSView *view) {
    int x, y;
    _cr_win32_view_origin(peer_of(view), &x, &y);
    return NSMakeRect(x, y, peer_of(view)->width, peer_of(view)->height);
}

static int count_colours(CGImageRef image, NSWindow *window, NSRect area) {
    uint32_t first = top_px(image, window, area.origin.x, area.origin.y);
    int different = 0;
    for (int y = 0; y < area.size.height; y++) {
        for (int x = 0; x < area.size.width; x++) {
            different += top_px(image, window, area.origin.x + x, area.origin.y + y) != first;
        }
    }
    return different;
}

/* --- Buttons --- */

static void test_push_button(void) {
    NSWindow *window = new_window(300, 200);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSButton *button = [NSButton buttonWithTitle:@"Save & close" target:target action:@selector(act:)];
    place(window, button, 10, 10, 140, 30);
    pump();
    HWND hwnd = native_of(button);
    ASSERT_TRUE(hwnd != NULL && GetParent(hwnd) == _cr_win32_window_hwnd(window));
    ASSERT_TRUE((GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_VISIBLE) != 0);
    WCHAR title[64];
    GetWindowTextW(hwnd, title, 64);
    ASSERT_TRUE(wcscmp(title, L"Save && close") == 0);

    double scale = window.backingScaleFactor;
    RECT r;
    GetWindowRect(hwnd, &r);
    ASSERT_DOUBLE_EQ(r.right - r.left, 140 * scale, 1);
    ASSERT_DOUBLE_EQ(r.bottom - r.top, 30 * scale, 1);
    MapWindowPoints(NULL, _cr_win32_window_hwnd(window), (POINT *)&r, 2);
    ASSERT_DOUBLE_EQ(r.left, 10 * scale, 1);
    ASSERT_DOUBLE_EQ(r.top, (200 - 40) * scale, 1);

    click_native(hwnd);
    ASSERT_EQ(target->actions, 1);
    ASSERT_TRUE(target->sender == button);
    PostMessageW(hwnd, WM_LBUTTONDBLCLK, MK_LBUTTON, MAKELPARAM(5, 5)); /* a second click */
    PostMessageW(hwnd, WM_LBUTTONUP, 0, MAKELPARAM(5, 5));
    pump();
    ASSERT_EQ(target->actions, 2);
    [button performClick:nil];
    ASSERT_EQ(target->actions, 3);

    button.enabled = NO;
    ASSERT_TRUE(!IsWindowEnabled(hwnd));
    [button performClick:nil];
    ASSERT_EQ(target->actions, 3);
    button.enabled = YES;

    int minW, minH, natW, natH;
    _crb_view_preferred_size([button _peer], &minW, &minH, &natW, &natH);
    ASSERT_TRUE(natW >= 75 && natW < 200 && natH >= 24 && natH < 34);
    NSButton *wide = [NSButton buttonWithTitle:@"A much longer title, which needs more room than that"
                                        target:nil
                                        action:NULL];
    int wideW;
    _crb_view_preferred_size([wide _peer], &minW, &minH, &wideW, &natH);
    ASSERT_TRUE(wideW > natW + 100);
    [window close];
}

static void test_default_button_and_borderless(void) {
    NSWindow *window = new_window(300, 100);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:target action:@selector(act:)];
    ok.keyEquivalent = @"\r";
    place(window, ok, 10, 10, 80, 28);
    NSButton *flat = [NSButton buttonWithTitle:@"Flat" target:target action:@selector(act:)];
    flat.bordered = NO;
    place(window, flat, 100, 10, 80, 28);
    pump();
    ASSERT_EQ(GetWindowLongPtrW(native_of(ok), GWL_STYLE) & 15, BS_DEFPUSHBUTTON);
    ASSERT_EQ(GetWindowLongPtrW(native_of(flat), GWL_STYLE) & 15, BS_OWNERDRAW);
    /* Return in the window presses the default button */
    key(_cr_win32_window_hwnd(window), VK_RETURN);
    ASSERT_EQ(target->actions, 1);
    ASSERT_TRUE(target->sender == ok);
    click_native(native_of(flat));
    ASSERT_EQ(target->actions, 2);
    [window close];
}

static void test_check_box_and_radio_buttons(void) {
    NSWindow *window = new_window(300, 100);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSButton *check = [NSButton checkboxWithTitle:@"Repeat" target:target action:@selector(act:)];
    place(window, check, 10, 70, 100, 20);
    NSButton *first = [NSButton radioButtonWithTitle:@"One" target:target action:@selector(act:)];
    /* (the same action made at run time: another pointer, the same group) */
    NSButton *second = [NSButton radioButtonWithTitle:@"Two" target:target action:NSSelectorFromString(@"act:")];
    place(window, first, 10, 40, 100, 20);
    place(window, second, 10, 10, 100, 20);
    pump();

    ASSERT_EQ(check.state, NSControlStateValueOff);
    check.state = NSControlStateValueOn;
    ASSERT_EQ(check.state, NSControlStateValueOn);
    ASSERT_EQ(target->actions, 0);
    click_native(native_of(check));
    ASSERT_EQ(check.state, NSControlStateValueOff);
    ASSERT_EQ(target->actions, 1);
    [check performClick:nil];
    ASSERT_EQ(check.state, NSControlStateValueOn);
    ASSERT_EQ(target->actions, 2);

    first.state = NSControlStateValueOn;
    click_native(native_of(second));
    ASSERT_EQ(second.state, NSControlStateValueOn);
    ASSERT_EQ(first.state, NSControlStateValueOff);
    ASSERT_TRUE(target->sender == second);
    int actions = target->actions;
    click_native(native_of(second)); /* it stays on */
    ASSERT_EQ(second.state, NSControlStateValueOn);
    ASSERT_EQ(target->actions, actions + 1);
    first.state = NSControlStateValueOn;
    ASSERT_EQ(second.state, NSControlStateValueOff);

    int minW, minH, natW, natH;
    _crb_view_preferred_size([check _peer], &minW, &minH, &natW, &natH);
    ASSERT_TRUE(natW > 40 && natW < 120 && natH >= 20 && natH < 30);
    [window close];
}

/* What a screen reader calls the control */
static NSString *accessible_name(NSView *view) {
    WCHAR name[100];
    HRESULT result = cr_test_accessible_name(native_of(view), name, 100);
    if (FAILED(result)) return [NSString stringWithFormat:@"(error %lx)", (unsigned long)result];
    return [NSString stringWithCharacters:(const unichar *)name length:wcslen(name)];
}

static BOOL is_annotated(HWND hwnd, const wchar_t *name) {
    const wchar_t *annotated = cr_test_annotated_name(hwnd);
    return annotated && wcscmp(annotated, name) == 0;
}

static void annotate_titles(HWND *checkHandle, HWND *radioHandle) {
    NSWindow *window = new_window(300, 100);
    NSButton *check = [NSButton checkboxWithTitle:@"Drag & drop" target:nil action:NULL];
    NSButton *radio = [NSButton radioButtonWithTitle:@"One" target:nil action:NULL];
    place(window, check, 10, 70, 200, 20);
    place(window, radio, 10, 40, 200, 20);
    pump();
    *checkHandle = native_of(check);
    *radioHandle = native_of(radio);
    ASSERT_TRUE(cr_test_annotated_name(*checkHandle) == NULL);

    check.imagePosition = NSImageOnly;
    radio.imagePosition = NSImageOnly;
    ASSERT_TRUE(is_annotated(*checkHandle, L"Drag & drop"));
    ASSERT_TRUE(is_annotated(*radioHandle, L"One"));
    check.title = @"Another";
    ASSERT_TRUE(is_annotated(*checkHandle, L"Another"));
    ASSERT_EQ(GetWindowTextLengthW(*checkHandle), 0); /* (what it draws) */

    check.imagePosition = NSImageLeft;
    ASSERT_TRUE(cr_test_annotated_name(*checkHandle) == NULL);
    check.imagePosition = NSImageOnly;
    ASSERT_TRUE(is_annotated(*checkHandle, L"Another"));

    [check removeFromSuperview]; /* (the radio button goes with its window) */
    [window close];
}

/* The title which a check box or radio button does not draw is given to the system as the name of the native control, and
   is taken back when it shows again and before the control is gone */
static void test_title_which_is_not_shown_is_annotated(void) {
    HWND check = NULL, radio = NULL;
    ASSERT_EQ(cr_test_annotations_begin(), S_OK);
    @autoreleasepool {
        annotate_titles(&check, &radio);
    }
    pump();
    cr_test_annotations_end();
    ASSERT_TRUE(!IsWindow(check) && !IsWindow(radio));
    ASSERT_TRUE(cr_test_annotated_name(check) == NULL);
    ASSERT_TRUE(cr_test_annotated_name(radio) == NULL);
}

/* A check box or radio button which does not draw its title is still called by it */
static void test_check_box_without_its_title_keeps_its_name(void) {
    NSWindow *window = new_window(300, 100);
    NSButton *check = [NSButton checkboxWithTitle:@"Drag & drop" target:nil action:NULL];
    NSButton *radio = [NSButton radioButtonWithTitle:@"One" target:nil action:NULL];
    place(window, check, 10, 70, 200, 20);
    place(window, radio, 10, 40, 200, 20);
    pump();
    ASSERT_TRUE([accessible_name(radio) isEqualToString:@"One"]);

    check.imagePosition = NSImageOnly;
    radio.imagePosition = NSImageOnly;
    ASSERT_EQ(GetWindowTextLengthW(native_of(check)), 0); /* (what it draws) */
    if (_cr_accessible_set_name(native_of(check), L"Drag & drop") == E_NOTIMPL) {
        [window close];
        SKIP_TEST("the AccPropServices of wine are not implemented");
    }
    ASSERT_TRUE([accessible_name(check) isEqualToString:@"Drag & drop"]);
    ASSERT_TRUE([accessible_name(radio) isEqualToString:@"One"]);

    check.title = @"Another";
    ASSERT_TRUE([accessible_name(check) isEqualToString:@"Another"]);
    ASSERT_EQ(GetWindowTextLengthW(native_of(check)), 0);

    /* The title shows again: the name is the text of the control, also when that changes */
    check.imagePosition = NSImageLeft;
    ASSERT_TRUE([accessible_name(check) isEqualToString:@"Another"]);
    SetWindowTextW(native_of(check), L"Text");
    ASSERT_TRUE([accessible_name(check) isEqualToString:@"Text"]);
    [window close];
}

/* A check box whose title is wider than the control breaks it into lines, as AppKit's does, where the frame holds
   them (the native control's own breaking, its box beside the first line); in a frame of one line it shows the
   beginning of the title and an ellipsis. Auto Layout makes a check box which is held narrower than its title as
   high as its lines; it is never narrower than its widest word. */
static void test_check_box_title_breaks_into_lines(void) {
    NSWindow *window = new_window(320, 200);
    NSString *title = @"Disable the option again after it was triggered";
    NSButton *roomy = [NSButton checkboxWithTitle:title target:nil action:NULL];
    place(window, roomy, 10, 130, 150, 66);
    NSButton *low = [NSButton checkboxWithTitle:title target:nil action:NULL];
    place(window, low, 10, 110, 150, 20);
    NSButton *pinned = [NSButton checkboxWithTitle:title target:nil action:NULL];
    pinned.translatesAutoresizingMaskIntoConstraints = NO;
    [window.contentView addSubview:pinned];
    [pinned.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor constant:10].active = YES;
    [pinned.topAnchor constraintEqualToAnchor:window.contentView.topAnchor constant:110].active = YES;
    [pinned.widthAnchor constraintEqualToConstant:150].active = YES;
    [window makeKeyAndOrderFront:nil];
    pump();
    pump();

    WCHAR text[128];
    GetWindowTextW(native_of(roomy), text, 128);
    ASSERT_TRUE(wcscmp(text, L"Disable the option again after it was triggered") == 0);
    LONG_PTR style = GetWindowLongPtrW(native_of(roomy), GWL_STYLE);
    ASSERT_TRUE((style & BS_MULTILINE) != 0);
    ASSERT_EQ(style & (BS_TOP | BS_BOTTOM), BS_TOP);
    GetWindowTextW(native_of(low), text, 128);
    size_t n = wcslen(text);
    ASSERT_TRUE(n > 3 && n < 40 && text[n - 1] == 0x2026);
    ASSERT_EQ(GetWindowLongPtrW(native_of(low), GWL_STYLE) & (BS_TOP | BS_BOTTOM), 0);

    CRViewPeer peer = [roomy _peer];
    ASSERT_TRUE(_crb_view_height_depends_on_width(peer));
    int minW, natW, minH, natH, narrowMin, narrowH;
    _crb_view_measure(peer, NO, -1, &minW, &natW);
    _crb_view_measure(peer, YES, -1, &minH, &natH);
    _crb_view_measure(peer, YES, 150, &narrowMin, &narrowH);
    ASSERT_TRUE(natW > 200);
    ASSERT_TRUE(minW > 23 && minW < 100); /* the box and "triggered" */
    ASSERT_TRUE(natH >= 20 && natH < 30);
    ASSERT_TRUE(narrowH >= 2 * natH - 8);

    /* the layout: as wide as held, as high as its lines, the whole title shown */
    ASSERT_DOUBLE_EQ(pinned.frame.size.width, 150, 0.5);
    ASSERT_DOUBLE_EQ(pinned.frame.size.height, narrowH, 0.5);
    GetWindowTextW(native_of(pinned), text, 128);
    ASSERT_TRUE(wcscmp(text, L"Disable the option again after it was triggered") == 0);
    /* a title which fits shows in one line, the box in the middle of it */
    roomy.title = @"Short";
    pump();
    GetWindowTextW(native_of(roomy), text, 128);
    ASSERT_TRUE(wcscmp(text, L"Short") == 0);
    ASSERT_EQ(GetWindowLongPtrW(native_of(roomy), GWL_STYLE) & (BS_TOP | BS_BOTTOM), 0);
    [window close];
}

/* setButtonType: changes the look and behaviour of a button, not the button: no action is sent */
static void test_button_type_change_sends_no_action(void) {
    NSWindow *window = new_window(300, 100);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSButton *button = [NSButton buttonWithTitle:@"On" target:target action:@selector(act:)];
    place(window, button, 10, 10, 100, 24);
    button.state = NSControlStateValueOn;
    pump();
    [button setButtonType:NSButtonTypeSwitch];
    pump();
    ASSERT_EQ(button.state, NSControlStateValueOn);
    ASSERT_EQ(target->actions, 0);
    [button setButtonType:NSButtonTypeRadio];
    pump();
    ASSERT_EQ(button.state, NSControlStateValueOn);
    ASSERT_EQ(target->actions, 0);
    [window close];
}

static void test_button_type_change_keeps_the_button_in_place(void) {
    NSWindow *window = new_window(300, 100);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSButton *button = [NSButton buttonWithTitle:@"Shuffle" target:target action:@selector(act:)];
    place(window, button, 10, 40, 120, 24);
    button.font = [NSFont systemFontOfSize:17.0];
    /* a sibling above it, which overlaps it */
    NSButton *above = [NSButton buttonWithTitle:@"Above" target:nil action:NULL];
    place(window, above, 100, 40, 80, 24);
    pump();
    [window makeFirstResponder:button];
    NSRect frame = peer_frame(button), viewFrame = button.frame;
    _CRWin32View *parent = peer_of(window.contentView);
    NSUInteger index = [parent->children indexOfObject:peer_of(button)];

    [button setButtonType:NSButtonTypeSwitch];
    pump();
    ASSERT_TRUE(peer_of(button)->parent == parent);
    ASSERT_EQ([parent->children indexOfObject:peer_of(button)], index);
    ASSERT_EQ(parent->children.count, 2);
    HWND hwnd = native_of(button);
    ASSERT_TRUE(GetParent(hwnd) == _cr_win32_window_hwnd(window));
    ASSERT_TRUE((GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_VISIBLE) != 0);
    ASSERT_TRUE(GetWindow(hwnd, GW_HWNDPREV) == native_of(above));
    ASSERT_TRUE(NSEqualRects(peer_frame(button), frame));
    ASSERT_TRUE(NSEqualRects(button.frame, viewFrame));
    WCHAR title[64];
    GetWindowTextW(hwnd, title, 64);
    ASSERT_TRUE(wcscmp(title, L"Shuffle") == 0);
    ASSERT_DOUBLE_EQ(((_CRWin32Control *)peer_of(button))->fontSize, 17.0, 0.01);
    ASSERT_TRUE(window.firstResponder == button);
    ASSERT_TRUE(IsWindowEnabled(hwnd));
    click_native(hwnd);
    ASSERT_EQ(target->actions, 1);
    ASSERT_TRUE(target->sender == button);

    /* a disabled and hidden button stays so when its picture replaces the control once more */
    button.enabled = NO;
    button.hidden = YES;
    NSImage *picture = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
    [picture lockFocus];
    [picture unlockFocus];
    button.image = picture;
    pump();
    ASSERT_TRUE(native_of(button) != hwnd);
    ASSERT_TRUE(peer_of(button)->parent == parent);
    ASSERT_TRUE(!IsWindowEnabled(native_of(button)));
    ASSERT_TRUE((GetWindowLongPtrW(native_of(button), GWL_STYLE) & WS_VISIBLE) == 0);
    button.hidden = NO;
    pump();
    ASSERT_TRUE((GetWindowLongPtrW(native_of(button), GWL_STYLE) & WS_VISIBLE) != 0);
    ASSERT_TRUE(GetWindow(native_of(button), GW_HWNDPREV) == native_of(above));
    ASSERT_TRUE(NSEqualRects(peer_frame(button), frame));
    [window close];
}

/* --- Popup --- */

static void test_popup_button(void) {
    NSWindow *window = new_window(300, 100);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    popup.target = target;
    popup.action = @selector(act:);
    ASSERT_EQ(popup.indexOfSelectedItem, -1);
    [popup addItemsWithTitles:@[ @"First", @"Second", @"Third" ]];
    ASSERT_EQ(popup.indexOfSelectedItem, 0);
    place(window, popup, 10, 40, 160, 30);
    pump();
    [popup selectItemAtIndex:2];
    ASSERT_STR_EQ(popup.titleOfSelectedItem.UTF8String, "Third");
    ASSERT_EQ(target->actions, 0);
    key(native_of(popup), VK_UP);
    ASSERT_EQ(popup.indexOfSelectedItem, 1);
    ASSERT_EQ(target->actions, 1);

    int minW, minH, natW, natH;
    _crb_view_preferred_size([popup _peer], &minW, &minH, &natW, &natH);
    ASSERT_TRUE(natW > 60 && natW < 160 && natH >= 20 && natH <= 32);
    /* the closed control is in the frame, whatever the size of its list */
    RECT r;
    GetWindowRect(native_of(popup), &r);
    ASSERT_TRUE(r.bottom - r.top <= (int)(40 * window.backingScaleFactor));

    [popup removeAllItems];
    ASSERT_EQ(popup.numberOfItems, 0);
    ASSERT_EQ(popup.indexOfSelectedItem, -1);
    [window close];
}

/* Items added to the popup button's menu reach the control, as AppKit's do */
static void test_popup_button_menu_items(void) {
    NSWindow *window = new_window(300, 100);
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    place(window, popup, 10, 40, 160, 30);
    pump();
    [popup.menu addItemWithTitle:@"One" action:NULL keyEquivalent:@""];
    [popup.menu addItemWithTitle:@"Two" action:NULL keyEquivalent:@""];
    ASSERT_EQ(popup.numberOfItems, 2);
    ASSERT_EQ(popup.indexOfSelectedItem, 0);
    ASSERT_EQ(SendMessageW(native_of(popup), CB_GETCOUNT, 0, 0), 2);
    [popup selectItemAtIndex:1];
    [popup.menu insertItemWithTitle:@"Zero" action:NULL keyEquivalent:@"" atIndex:0];
    ASSERT_EQ(SendMessageW(native_of(popup), CB_GETCOUNT, 0, 0), 3);
    ASSERT_STR_EQ(popup.titleOfSelectedItem.UTF8String, "Two");
    ASSERT_STR_EQ([popup itemAtIndex:0].title.UTF8String, "Zero");
    [popup.menu removeItemAtIndex:0];
    ASSERT_EQ(SendMessageW(native_of(popup), CB_GETCOUNT, 0, 0), 2);
    [popup addItemWithTitle:@"Three"];
    ASSERT_EQ(popup.menu.numberOfItems, 3);
    [popup removeAllItems];
    ASSERT_EQ(popup.menu.numberOfItems, 0);
    ASSERT_EQ(SendMessageW(native_of(popup), CB_GETCOUNT, 0, 0), 0);
    [window close];
}

/* --- Slider --- */

static void test_slider(void) {
    NSWindow *window = new_window(300, 200);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSSlider *slider = [NSSlider sliderWithValue:50 minValue:10 maxValue:1000 target:target action:@selector(act:)];
    place(window, slider, 10, 160, 200, 24);
    pump();
    ASSERT_DOUBLE_EQ(slider.doubleValue, 50, 1e-9);
    slider.doubleValue = 100;
    ASSERT_DOUBLE_EQ(slider.doubleValue, 100, 1e-9);
    slider.doubleValue = 5000;
    ASSERT_DOUBLE_EQ(slider.doubleValue, 1000, 1e-9);
    slider.doubleValue = 100;
    ASSERT_EQ(target->actions, 0);
    HWND hwnd = native_of(slider);
    ASSERT_DOUBLE_EQ(SendMessageW(hwnd, TBM_GETPOS, 0, 0), 909, 1); /* (100 - 10) / 990 of 10000 */
    key(hwnd, VK_RIGHT);
    ASSERT_EQ(target->actions, 1);
    ASSERT_DOUBLE_EQ(slider.doubleValue, 10 + 990 * 0.1009, 0.2);
    key(hwnd, VK_END);
    ASSERT_DOUBLE_EQ(slider.doubleValue, 1000, 1e-9);
    ASSERT_EQ(target->actions, 2);
    /* the wheel does not move it */
    PostMessageW(hwnd, WM_MOUSEWHEEL, MAKEWPARAM(0, -WHEEL_DELTA), 0);
    pump();
    ASSERT_DOUBLE_EQ(slider.doubleValue, 1000, 1e-9);
    ASSERT_EQ(target->actions, 2);

    NSSlider *upright = [NSSlider sliderWithValue:0 minValue:0 maxValue:100 target:target action:@selector(act:)];
    upright.vertical = YES;
    place(window, upright, 250, 10, 24, 150);
    pump();
    key(native_of(upright), VK_UP); /* up is more */
    ASSERT_DOUBLE_EQ(upright.doubleValue, 1, 1e-9);
    int minW, minH, natW, natH;
    _crb_view_preferred_size([upright _peer], &minW, &minH, &natW, &natH);
    ASSERT_TRUE(natW == 16 && natH == 150);
    [window close];
}

/* The control size of a slider: 16, 14 or 12 points across the track (measured on macOS 27); the thumb is as large, in
   the middle of the frame, and the trackbar's window is large enough for all of it */
static void test_the_control_size_of_a_slider(void) {
    static const NSUInteger controlSizes[] = { NSControlSizeRegular, NSControlSizeSmall, NSControlSizeMini };
    static const int points[] = { 16, 14, 12 };
    int wrong = 0;
    for (int i = 0; i < 3; i++) {
        for (int vertical = 0; vertical < 2; vertical++) {
            NSWindow *window = new_window(300, 200);
            NSSlider *slider = [NSSlider sliderWithValue:50 minValue:0 maxValue:100 target:nil action:NULL];
            slider.vertical = vertical;
            slider.controlSize = controlSizes[i];
            NSSize wants = slider.intrinsicContentSize;
            int across = (int)(vertical ? wants.width : wants.height);
            place(window, slider, 40, 20, vertical ? across : 150, vertical ? 150 : across);
            [window makeKeyAndOrderFront:nil];
            pump();
            HWND hwnd = native_of(slider);
            RECT thumb, client;
            SendMessageW(hwnd, TBM_GETTHUMBRECT, 0, (LPARAM)&thumb);
            GetClientRect(hwnd, &client);
            BOOL whole = thumb.left >= 0 && thumb.top >= 0 && thumb.right <= client.right && thumb.bottom <= client.bottom;
            MapWindowPoints(hwnd, _cr_win32_window_peer(window)->hwnd, (POINT *)&thumb, 2);
            double scale = window.backingScaleFactor;
            NSRect frame = peer_frame(slider);
            double size = (vertical ? thumb.right - thumb.left : thumb.bottom - thumb.top) / scale;
            double off = (vertical ? thumb.left + thumb.right : thumb.top + thumb.bottom) / 2.0 / scale -
                         (vertical ? NSMidX(frame) : NSMidY(frame));
            printf("    %d points, %s: wants %d, thumb %g, %g from the middle%s\n", points[i], vertical ? "upright" : "level", across,
                   size, off, whole ? "" : ", cut off");
            if (across != points[i] || fabs(size - points[i]) > 2 || fabs(off) > 1 || !whole) wrong++;
            [window close];
        }
    }
    ASSERT_EQ(wrong, 0);
}

/* --- Text fields --- */

static void test_label(void) {
    NSTextField *label = [NSTextField labelWithString:@"URL:"];
    ASSERT_STR_EQ(label.stringValue.UTF8String, "URL:");
    ASSERT_TRUE(native_of(label) == NULL);
    int minW, minH, natW, natH;
    _crb_view_preferred_size([label _peer], &minW, &minH, &natW, &natH);
    ASSERT_TRUE(natW > 15 && natW < 50 && natH >= 13 && natH <= 20);
    ASSERT_EQ(minW, natW);

    NSTextField *wrapping = [NSTextField wrappingLabelWithString:@"several words which do not fit on one short line"];
    ASSERT_TRUE(_crb_view_height_depends_on_width([wrapping _peer]));
    int oneLine, threeLines, narrow;
    _crb_view_measure([wrapping _peer], YES, 1000, NULL, &oneLine);
    _crb_view_measure([wrapping _peer], YES, 100, NULL, &threeLines);
    _crb_view_measure([wrapping _peer], NO, -1, &narrow, &natW);
    ASSERT_TRUE(threeLines >= 2 * oneLine);
    ASSERT_TRUE(narrow < natW / 2);

    NSWindow *window = new_window(200, 100);
    place(window, label, 10, 40, 100, 20);
    pump();
    CGImageRef image = _cr_win32_window_render(window);
    ASSERT_TRUE(count_colours(image, window, peer_frame(label)) > 20);
    label.stringValue = @"";
    pump();
    image = _cr_win32_window_render(window);
    ASSERT_EQ(count_colours(image, window, peer_frame(label)), 0);
    [window close];
}

static void test_text_field(void) {
    NSWindow *window = new_window(300, 120);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.target = target;
    field.action = @selector(act:);
    field.delegate = target;
    field.placeholderString = @"An address";
    ASSERT_STR_EQ(field.placeholderString.UTF8String, "An address");
    field.stringValue = @"one";
    ASSERT_EQ(target->changes, 0);
    place(window, field, 10, 70, 200, 24);
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = native_of(field);
    ASSERT_STR_EQ(field.stringValue.UTF8String, "one");

    [window makeFirstResponder:field];
    pump();
    ASSERT_TRUE(has_keyboard(window, field));
    SendMessageW(hwnd, EM_SETSEL, 3, 3);
    type(hwnd, L" two \x00e4");
    ASSERT_STR_EQ(field.stringValue.UTF8String, "one two \xc3\xa4");
    ASSERT_EQ(target->changes, 6);
    ASSERT_EQ(target->actions, 0);
    key(hwnd, VK_RETURN);
    ASSERT_EQ(target->actions, 1);
    ASSERT_EQ(target->ends, 1);
    ASSERT_STR_EQ(field.stringValue.UTF8String, "one two \xc3\xa4");

    /* Escape of a field (not a cell) leaves the text as it is (measured on macOS) */
    type(hwnd, L"!");
    key(hwnd, VK_ESCAPE);
    ASSERT_STR_EQ(field.stringValue.UTF8String, "one two \xc3\xa4!");

    /* the Edit menu's actions */
    ASSERT_TRUE(_crb_edit_validate([field _peer], @selector(selectAll:)));
    [field selectAll:nil];
    ASSERT_TRUE(_crb_edit_validate([field _peer], @selector(copy:)));
    [field delete:nil];
    ASSERT_STR_EQ(field.stringValue.UTF8String, "");
    ASSERT_TRUE(!_crb_edit_validate([field _peer], @selector(copy:)));

    /* Ctrl+A selects, and typing replaces */
    type(hwnd, L"abc");
    hold(VK_CONTROL);
    key(hwnd, 'A');
    hold(0);
    type(hwnd, L"d");
    ASSERT_STR_EQ(field.stringValue.UTF8String, "d");

    field.editable = NO;
    ASSERT_TRUE((GetWindowLongPtrW(hwnd, GWL_STYLE) & ES_READONLY) != 0);
    ASSERT_TRUE(!_crb_edit_validate([field _peer], @selector(paste:)));

    NSSecureTextField *secret = [[NSSecureTextField alloc] initWithFrame:NSZeroRect];
    ASSERT_TRUE((GetWindowLongPtrW(native_of(secret), GWL_STYLE) & ES_PASSWORD) != 0);

    int minW, minH, natW, natH;
    _crb_view_preferred_size([field _peer], &minW, &minH, &natW, &natH);
    ASSERT_TRUE(natW == 150 && natH >= 23 && natH <= 30);
    [window close];
}

static void test_search_field_and_tab(void) {
    NSWindow *window = new_window(300, 120);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    search.target = target;
    search.action = @selector(act:);
    ASSERT_STR_EQ(search.placeholderString.UTF8String, "Search");
    place(window, search, 10, 80, 200, 24);
    NSButton *button = [NSButton buttonWithTitle:@"Next" target:target action:@selector(act:)];
    place(window, button, 10, 20, 80, 28);
    [window makeKeyAndOrderFront:nil];
    pump();
    [window makeFirstResponder:search];
    pump();
    HWND hwnd = native_of(search);
    /* sent, not posted: no message loop runs, so the delay cannot elapse before the check, however slow the machine */
    SendMessageW(hwnd, WM_CHAR, 'a', 1);
    SendMessageW(hwnd, WM_CHAR, 'b', 1);
    ASSERT_EQ(target->actions, 0);
    for (int i = 0; i < 200 && !target->actions; i++) pump(); /* a moment after the last key press */
    ASSERT_EQ(target->actions, 1);

    key(hwnd, VK_TAB);
    ASSERT_TRUE(has_keyboard(window, button));
    ASSERT_STR_EQ(search.stringValue.UTF8String, "ab");
    key(native_of(button), VK_RETURN); /* the focused button's own press */
    ASSERT_EQ(target->actions, 2);
    ASSERT_TRUE(target->sender == button);
    [window close];
}

static BOOL has_red(CGImageRef image, NSWindow *window, NSView *view) {
    NSRect area = peer_frame(view);
    for (int y = 0; y < area.size.height; y++) {
        for (int x = 0; x < area.size.width; x++) {
            if (top_px(image, window, area.origin.x + x, area.origin.y + y) == 0xFFFF0000) return YES;
        }
    }
    return NO;
}

/* The colour which the parent of an entry gives its text */
static COLORREF edit_text_colour(NSWindow *window, NSView *field) {
    HDC dc = CreateCompatibleDC(NULL);
    SendMessageW(_cr_win32_window_hwnd(window), WM_CTLCOLOREDIT, (WPARAM)dc, (LPARAM)native_of(field));
    COLORREF colour = GetTextColor(dc);
    DeleteDC(dc);
    return colour;
}

static void test_text_color(void) {
    NSWindow *window = new_window(200, 100);
    NSTextField *label = [NSTextField labelWithString:@"MMMM"];
    label.font = [NSFont boldSystemFontOfSize:20];
    place(window, label, 10, 50, 100, 30);
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    place(window, field, 10, 10, 100, 24);
    pump();
    ASSERT_TRUE(!has_red(_cr_win32_window_render(window), window, label));
    COLORREF usual = edit_text_colour(window, field);

    label.textColor = [NSColor redColor];
    field.textColor = [NSColor redColor];
    pump();
    ASSERT_TRUE(has_red(_cr_win32_window_render(window), window, label));
    ASSERT_EQ(edit_text_colour(window, field), RGB(255, 0, 0));

    label.textColor = nil;
    field.textColor = nil;
    pump();
    ASSERT_TRUE(!has_red(_cr_win32_window_render(window), window, label));
    ASSERT_EQ(edit_text_colour(window, field), usual);
    [window close];
}

/* --- Segmented control and color well --- */

static void test_segmented_control(void) {
    NSWindow *window = new_window(300, 100);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSSegmentedControl *control = [NSSegmentedControl segmentedControlWithLabels:@[ @"Day", @"Week", @"Month" ]
                                                                    trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                          target:target
                                                                          action:@selector(act:)];
    control.selectedSegment = 0;
    int minW, minH, natW, natH;
    _crb_view_preferred_size([control _peer], &minW, &minH, &natW, &natH);
    ASSERT_TRUE(natW > 100 && natW < 250 && natH == 24);
    place(window, control, 10, 40, 220, 24);
    pump();
    _CRWin32View *group = peer_of(control);
    ASSERT_EQ(group->children.count, 3);
    _CRWin32View *last = group->children[2];
    ASSERT_DOUBLE_EQ(last->x + last->width, 220, 1);
    ASSERT_EQ(target->actions, 0);
    click_native(group->children[1]->hwnd);
    ASSERT_EQ(control.selectedSegment, 1);
    ASSERT_EQ(target->actions, 1);
    ASSERT_TRUE(!_crb_segment_is_on([control _peer], 0));
    ASSERT_TRUE(_crb_segment_is_on([control _peer], 1));
    click_native(group->children[1]->hwnd);
    ASSERT_TRUE(_crb_segment_is_on([control _peer], 1));
    [control setEnabled:NO forSegment:2];
    ASSERT_TRUE(!IsWindowEnabled(group->children[2]->hwnd));
    [control setWidth:80 forSegment:0];
    pump();
    ASSERT_EQ(group->children[0]->width, 80);
    [window close];
}

/* A click opens the colour panel for the well (the panel itself: test_color_panel.m) */
static void test_color_well(void) {
    NSWindow *window = new_window(200, 100);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSZeroRect];
    well.target = target;
    well.action = @selector(act:);
    well.color = [NSColor colorWithRed:1 green:0 blue:0 alpha:1];
    place(window, well, 10, 40, 44, 24);
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_EQ(target->actions, 0);
    click_native(native_of(well));
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    ASSERT_TRUE(panel.visible && well.active);
    ASSERT_DOUBLE_EQ(panel.color.redComponent, 1, 0);
    ASSERT_DOUBLE_EQ(panel.color.greenComponent, 0, 0);
    ASSERT_EQ(target->actions, 0);
    [panel close];
    ASSERT_TRUE(!well.active);
    [window close];
}

/* --- What paints itself --- */

static void test_separator_spinner_and_image_view(void) {
    NSWindow *window = new_window(200, 100);
    NSBox *line = [[NSBox alloc] initWithFrame:NSZeroRect];
    line.boxType = NSBoxSeparator;
    place(window, line, 0, 80, 200, 2);
    NSProgressIndicator *spinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    spinner.style = NSProgressIndicatorStyleSpinning;
    spinner.displayedWhenStopped = NO;
    place(window, spinner, 20, 20, 32, 32);
    NSImageView *view = [[NSImageView alloc] initWithFrame:NSZeroRect];
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    place(window, view, 100, 10, 80, 60);
    pump();
    CGImageRef image = _cr_win32_window_render(window);
    ASSERT_TRUE(count_colours(image, window, NSMakeRect(10, 14, 1, 10)) > 0);
    ASSERT_EQ(count_colours(image, window, peer_frame(spinner)), 0);
    ASSERT_EQ(count_colours(image, window, peer_frame(view)), 0);

    [spinner startAnimation:nil];
    pump();
    image = _cr_win32_window_render(window);
    ASSERT_TRUE(count_colours(image, window, peer_frame(spinner)) > 40);
    [spinner stopAnimation:nil];
    pump();
    image = _cr_win32_window_render(window);
    ASSERT_EQ(count_colours(image, window, peer_frame(spinner)), 0);

    /* a picture of 20 x 10 points, red, fills the width: 80 x 40 in the middle of 80 x 60 */
    view.image = [NSImage imageWithSize:NSMakeSize(20, 10)
                                flipped:NO
                         drawingHandler:^BOOL(NSRect rect) {
                             [[NSColor redColor] setFill];
                             [NSBezierPath fillRect:rect];
                             return YES;
                         }];
    pump();
    image = _cr_win32_window_render(window);
    NSRect f = peer_frame(view);
    ASSERT_EQ(top_px(image, window, f.origin.x + 40, f.origin.y + 30), 0xFFFF0000);
    ASSERT_EQ(top_px(image, window, f.origin.x + 2, f.origin.y + 12), 0xFFFF0000);
    ASSERT_TRUE(top_px(image, window, f.origin.x + 40, f.origin.y + 3) != 0xFFFF0000);
    [window close];
}

/* --- The selected item of a toolbar --- */

@interface CRSelectableToolbar : NSObject <NSToolbarDelegate>
@end

@implementation CRSelectableToolbar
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
    NSImage *image = [NSImage imageWithSize:NSMakeSize(20, 20)
                                    flipped:NO
                             drawingHandler:^BOOL(NSRect rect) {
                                 [(colored ? [NSColor redColor] : [NSColor blackColor]) setFill];
                                 [NSBezierPath fillRect:rect];
                                 return YES;
                             }];
    image.template = !colored;
    item.image = image;
    return item;
}
@end

/* What the button of a toolbar item draws, over the colour of the window, at one pixel per point */
static CGImageRef toolbar_face(_CRWin32Control *button) {
    CGContextRef c = CGBitmapContextCreateARGB32((size_t)button->width, (size_t)button->height);
    CRThemeRGB background = _crb_theme()->windowBackground;
    CGContextSetRGBFillColor(c, background.r, background.g, background.b, 1.0);
    CGContextFillRect(c, CGRectMake(0, 0, button->width, button->height));
    [button paintFace:c width:button->width height:button->height state:ODS_NOFOCUSRECT];
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return image;
}

static uint32_t argb(CRThemeRGB c) {
    return 0xFF000000u | (uint32_t)(c.r * 255 + 0.5) << 16 | (uint32_t)(c.g * 255 + 0.5) << 8 |
           (uint32_t)(c.b * 255 + 0.5);
}

/* The pixels of a colour, each channel within 40 of it: text is smoothed */
static int pixels_near(CGImageRef image, CRThemeRGB colour) {
    uint32_t want = argb(colour);
    int found = 0;
    for (int y = 0; y < (int)CGImageGetHeight(image); y++) {
        for (int x = 0; x < (int)CGImageGetWidth(image); x++) {
            uint32_t p = image_px(image, x, y);
            int matches = 1;
            for (int shift = 0; shift < 24; shift += 8) {
                matches &= abs((int)(p >> shift & 255) - (int)(want >> shift & 255)) <= 40;
            }
            found += matches;
        }
    }
    return found;
}

static void test_toolbar_selection(void) {
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSWindow *window = new_window(300, 100);
    CRSelectableToolbar *delegate = [[CRSelectableToolbar alloc] init];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"selection"];
    toolbar.delegate = delegate;
    window.toolbar = toolbar;
    toolbar.selectedItemIdentifier = @"first";
    pump();
    _CRWin32Window *w = _cr_win32_window_peer(window);
    _CRWin32View *bar = w->toolbar;
    ASSERT_EQ(bar->children.count, 3u);
    _CRWin32Control *first = (_CRWin32Control *)bar->children[0], *second = (_CRWin32Control *)bar->children[1],
                    *colored = (_CRWin32Control *)bar->children[2];
    CRThemeRGB accent = _crb_theme()->accentBackground, ink = _crb_theme()->windowForeground;
    uint32_t back = argb(_crb_theme()->windowBackground);
    /* the middle of the picture: 4 points from the top, 20 high */
    int x = first->width / 2, y = 14;

    SendMessageW(w->hwnd, WM_ACTIVATE, WA_ACTIVE, 0);
    CGImageRef image = toolbar_face(first);
    ASSERT_EQ(image_px(image, x, y), argb(accent)); /* the template picture */
    ASSERT_TRUE(image_px(image, 4, first->height / 2) != back); /* the grey background */
    ASSERT_TRUE(pixels_near(image, accent) > 400 + 10); /* and the label, besides the picture */
    CGImageRelease(image);

    image = toolbar_face(second);
    ASSERT_EQ(image_px(image, second->width / 2, y), 0xFF000000u);
    ASSERT_EQ(image_px(image, 4, second->height / 2), back);
    ASSERT_EQ(pixels_near(image, accent), 0);
    CGImageRelease(image);

    toolbar.selectedItemIdentifier = @"colored";
    image = toolbar_face(colored);
    ASSERT_EQ(image_px(image, colored->width / 2, y), 0xFFFF0000u);
    ASSERT_TRUE(pixels_near(image, accent) > 10); /* the label */
    CGImageRelease(image);

    /* a window which is not active: no accent, template pictures greyed, others as they are */
    toolbar.selectedItemIdentifier = @"first";
    SendMessageW(w->hwnd, WM_ACTIVATE, WA_INACTIVE, 0);
    image = toolbar_face(first);
    ASSERT_EQ(pixels_near(image, accent), 0);
    ASSERT_TRUE(image_px(image, 4, first->height / 2) != back);
    ASSERT_TRUE(image_px(image, x, y) != image_px(image, 4, first->height / 2));
    ASSERT_TRUE(pixels_near(image, ink) == 0);
    CGImageRelease(image);
    image = toolbar_face(colored);
    ASSERT_EQ(image_px(image, colored->width / 2, y), 0xFFFF0000u);
    CGImageRelease(image);

    [window close];
    NSApp.appearance = nil;
}

/* --- Native controls in the view tree --- */

static void test_clipping_hiding_and_moving(void) {
    NSWindow *window = new_window(200, 100);
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 60, 60)];
    [window.contentView addSubview:box];
    NSButton *button = [NSButton buttonWithTitle:@"Clipped" target:nil action:NULL];
    button.frame = NSMakeRect(20, 10, 100, 30);
    [box addSubview:button];
    pump();
    HWND hwnd = native_of(button);
    RECT region;
    /* a view cuts off what is in it only if it clips (clipsToBounds, or its layer's masksToBounds) */
    ASSERT_TRUE(GetWindowRgnBox(hwnd, &region) == 0);
    box.clipsToBounds = YES;
    pump();
    ASSERT_TRUE(GetWindowRgnBox(hwnd, &region) != 0);
    ASSERT_DOUBLE_EQ(region.right, 40 * window.backingScaleFactor, 1);
    box.wantsLayer = YES;
    box.layer.masksToBounds = NO;
    pump();
    ASSERT_TRUE(GetWindowRgnBox(hwnd, &region) == 0);
    box.layer.masksToBounds = YES;
    pump();
    ASSERT_TRUE(GetWindowRgnBox(hwnd, &region) != 0);

    button.hidden = YES;
    pump();
    ASSERT_TRUE((GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_VISIBLE) == 0);
    button.hidden = NO;
    box.hidden = YES;
    pump();
    ASSERT_TRUE((GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_VISIBLE) == 0);
    box.hidden = NO;
    pump();
    ASSERT_TRUE((GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_VISIBLE) != 0);

    /* out of its window and into another: the same control, which keeps its state */
    button.enabled = NO;
    [button removeFromSuperview];
    ASSERT_TRUE(IsWindow(hwnd) && GetParent(hwnd) != _cr_win32_window_hwnd(window));
    NSWindow *other = new_window(200, 100);
    [other.contentView addSubview:button];
    pump();
    ASSERT_TRUE(GetParent(hwnd) == _cr_win32_window_hwnd(other));
    ASSERT_TRUE(!IsWindowEnabled(hwnd));
    /* a window which the system destroys does not take the controls along */
    DestroyWindow(_cr_win32_window_hwnd(other));
    ASSERT_TRUE(IsWindow(hwnd));

    CGFloat before;
    int minW, minH, natW, natH;
    _crb_view_preferred_size([button _peer], &minW, &minH, &natW, &natH);
    before = natW;
    button.font = [NSFont boldSystemFontOfSize:26];
    _crb_view_preferred_size([button _peer], &minW, &minH, &natW, &natH);
    ASSERT_TRUE(natW > before && natH > 28);
    [window close];
}

/* --- Rounded toolbar buttons and segmented controls, the search field, a popup in a container --- */

@interface _CRWin32Control (SearchFrameTest)
- (void)paintSearchFrame:(CGContextRef)c width:(CGFloat)w height:(CGFloat)h focused:(BOOL)focused;
@end

static CGImageRef painted(int w, int h, double scale, void (^paint)(CGContextRef c));

/* The pixel which a colour gives on the bitmaps of the controls */
static uint32_t rgb_px(CRThemeRGB colour) {
    CGImageRef image = painted(1, 1, 1, ^(CGContextRef c) {
        CGContextSetRGBFillColor(c, colour.r, colour.g, colour.b, 1.0);
        CGContextFillRect(c, CGRectMake(0, 0, 1, 1));
    });
    uint32_t px = image_px(image, 0, 0);
    CGImageRelease(image);
    return px;
}

/* What `paint` draws at a scale over the window background, as a picture of w x h points */
static CGImageRef painted(int w, int h, double scale, void (^paint)(CGContextRef c)) {
    CGContextRef c = CGBitmapContextCreateARGB32((size_t)(w * scale), (size_t)(h * scale));
    CRThemeRGB background = _crb_theme()->windowBackground;
    CGContextSetRGBFillColor(c, background.r, background.g, background.b, 1.0);
    CGContextFillRect(c, CGRectMake(0, 0, w * scale, h * scale));
    CGContextScaleCTM(c, scale, scale);
    paint(c);
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return image;
}

static int red_of(uint32_t px) {
    return (px >> 16) & 255;
}

static NSSegmentedControl *five_segments(NSWindow *window, NSInteger style) {
    NSSegmentedControl *control = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 120, 24)];
    control.segmentStyle = style;
    control.trackingMode = NSSegmentSwitchTrackingMomentary;
    control.segmentCount = 5;
    for (NSInteger i = 0; i < 5; i++) {
        [control setLabel:@"M" forSegment:i];
        [control setWidth:24 forSegment:i];
    }
    place(window, control, 10, 40, 120, 24);
    pump();
    return control;
}

/* The ends of a rounded segmented control are rounded (the corner pixel is what is behind it), its middle is filled
   and a thin separator lies between the segments; at 1x and 2x */
static void test_rounded_segmented_control(void) {
    NSWindow *window = new_window(300, 100);
    NSSegmentedControl *control = five_segments(window, NSSegmentStyleRounded);
    _CRWin32View *group = peer_of(control);
    ASSERT_EQ(group->children.count, 5);
    uint32_t back = rgb_px(_crb_theme()->windowBackground);
    for (int scale = 1; scale <= 2; scale++) {
        _CRWin32Control *segs[5];
        CGImageRef pictures[5];
        for (int i = 0; i < 5; i++) {
            segs[i] = (_CRWin32Control *)group->children[(NSUInteger)i];
            _CRWin32Control *s = segs[i];
            pictures[i] = painted(s->width, s->height, scale, ^(CGContextRef c) {
                [s paintFace:c width:s->width height:s->height state:ODS_NOFOCUSRECT];
            });
        }
        int w = segs[0]->width * scale, h = segs[0]->height * scale;
        /* the outer corners: behind the control */
        ASSERT_EQ(image_px(pictures[0], 0, 0), back);
        ASSERT_EQ(image_px(pictures[0], 0, h - 1), back);
        ASSERT_EQ(image_px(pictures[4], segs[4]->width * scale - 1, 0), back);
        ASSERT_EQ(image_px(pictures[4], segs[4]->width * scale - 1, h - 1), back);
        /* their other corners, and the corners between segments, are not rounded */
        ASSERT_TRUE(image_px(pictures[0], w - 1, 0) != back);
        ASSERT_TRUE(image_px(pictures[4], 0, 0) != back);
        ASSERT_TRUE(image_px(pictures[2], 0, h - 1) != back && image_px(pictures[2], w - 1, h - 1) != back);
        /* the middle of the left edge is filled (not a frame: the fill alone), 6 pt in from the corner too */
        ASSERT_TRUE(image_px(pictures[0], 0, h / 2) != back);
        ASSERT_TRUE(image_px(pictures[0], 6 * scale, 0) != back);
        /* a separator: darker than the fill beside it, in the middle and not at the ends */
        uint32_t fill = image_px(pictures[1], 3 * scale, 2 * scale);
        ASSERT_TRUE(fill != back);
        ASSERT_TRUE(red_of(image_px(pictures[1], 0, h / 2)) < red_of(fill));
        ASSERT_EQ(image_px(pictures[1], 0, 2 * scale), fill);
        ASSERT_EQ(image_px(pictures[1], 0, h - 2 * scale), fill);
        for (int i = 0; i < 5; i++) CGImageRelease(pictures[i]);
    }
    [window close];
}

/* The sidebar button is one segment: rounded on both sides */
static void test_one_segment_is_rounded_on_both_sides(void) {
    NSWindow *window = new_window(300, 100);
    NSSegmentedControl *control = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 24, 24)];
    control.segmentStyle = NSSegmentStyleRounded;
    control.segmentCount = 1;
    [control setLabel:@"M" forSegment:0];
    [control setWidth:24 forSegment:0];
    place(window, control, 10, 40, 24, 24);
    pump();
    _CRWin32Control *segment = (_CRWin32Control *)peer_of(control)->children[0];
    uint32_t back = rgb_px(_crb_theme()->windowBackground);
    for (int scale = 1; scale <= 2; scale++) {
        CGImageRef picture = painted(24, 24, scale, ^(CGContextRef c) {
            [segment paintFace:c width:24 height:24 state:ODS_NOFOCUSRECT];
        });
        int e = 24 * scale - 1;
        ASSERT_EQ(image_px(picture, 0, 0), back);
        ASSERT_EQ(image_px(picture, e, 0), back);
        ASSERT_EQ(image_px(picture, 0, e), back);
        ASSERT_EQ(image_px(picture, e, e), back);
        ASSERT_TRUE(image_px(picture, 12 * scale, 2 * scale) != back);
        CGImageRelease(picture);
    }
    [window close];
}

/* The small square style (the bar under a table) keeps its square frame */
static void test_small_square_segmented_control_stays_square(void) {
    NSWindow *window = new_window(300, 100);
    NSSegmentedControl *control = five_segments(window, NSSegmentStyleSmallSquare);
    _CRWin32Control *first = (_CRWin32Control *)peer_of(control)->children[0];
    uint32_t back = rgb_px(_crb_theme()->windowBackground);
    for (int scale = 1; scale <= 2; scale++) {
        CGImageRef picture = painted(first->width, first->height, scale, ^(CGContextRef c) {
            [first paintFace:c width:first->width height:first->height state:ODS_NOFOCUSRECT];
        });
        ASSERT_TRUE(image_px(picture, 0, 0) != back); /* the frame reaches the corner */
        CGImageRelease(picture);
    }
    [window close];
}

/* The pixels in which two pictures of the same size differ */
static int count_differences(CGImageRef a, CGImageRef b) {
    int w = (int)CGImageGetWidth(a), h = (int)CGImageGetHeight(a), different = 0;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) different += image_px(a, x, y) != image_px(b, x, y);
    }
    return different;
}

/* The pointer moves over a native control: it is put there first, so that the system does not report at once that it
   left again */
static void hover(HWND hwnd) {
    RECT r;
    GetWindowRect(hwnd, &r);
    SetCursorPos((r.left + r.right) / 2, (r.top + r.bottom) / 2);
    SendMessageW(hwnd, WM_MOUSEMOVE, 0, MAKELPARAM((r.right - r.left) / 2, (r.bottom - r.top) / 2));
}

/* An owner drawn button with a frame is lit while the pointer is over it, as the system's buttons beside it are, and
   is darker still while it is pressed; it is as before once the pointer left. A button without a frame is not lit
   (AppKit's borderless button is not). A segment and a color well are lit as well. */
static void test_owner_drawn_buttons_are_lit_under_the_pointer(void) {
    NSWindow *window = new_window(300, 120);
    NSButton *round = [NSButton buttonWithTitle:@"" target:nil action:NULL];
    round.bezelStyle = NSBezelStyleCircular;
    place(window, round, 10, 75, 30, 30);
    NSButton *flat = [NSButton buttonWithTitle:@"Flat" target:nil action:NULL];
    flat.bordered = NO;
    place(window, flat, 50, 75, 80, 28);
    NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSZeroRect];
    place(window, well, 200, 75, 44, 24);
    NSSegmentedControl *segments = five_segments(window, NSSegmentStyleRounded);
    [window makeKeyAndOrderFront:nil];
    pump();
    _CRWin32Control *segment = (_CRWin32Control *)peer_of(segments)->children[2];
    NSArray<_CRWin32Control *> *peers = @[ (_CRWin32Control *)peer_of(round), (_CRWin32Control *)peer_of(flat), segment,
                                           (_CRWin32Control *)peer_of(well) ];
    for (NSUInteger i = 0; i < peers.count; i++) {
        _CRWin32Control *p = peers[i];
        ASSERT_TRUE(p->ownerDrawn);
        CGImageRef (^face)(UINT) = ^CGImageRef(UINT state) {
            return painted(p->width, p->height, 1, ^(CGContextRef c) {
                [p paintFace:c width:p->width height:p->height state:state | ODS_NOFOCUSRECT];
            });
        };
        CGImageRef plain = face(0), pressed = face(ODS_SELECTED);
        hover(p->hwnd);
        CGImageRef lit = face(0), litPressed = face(ODS_SELECTED);
        SendMessageW(p->hwnd, WM_MOUSELEAVE, 0, 0);
        CGImageRef left = face(0);
        ASSERT_EQ(count_differences(left, plain), 0);
        if (p == (_CRWin32Control *)peer_of(flat)) {
            ASSERT_EQ(count_differences(lit, plain), 0);
        } else {
            ASSERT_TRUE(count_differences(lit, plain) > 20);
            ASSERT_TRUE(count_differences(pressed, plain) > 20);
            ASSERT_TRUE(count_differences(pressed, lit) > 20);
            ASSERT_EQ(count_differences(litPressed, pressed), 0); /* pressed is pressed, under the pointer or not */
        }
        CGImageRelease(plain);
        CGImageRelease(pressed);
        CGImageRelease(lit);
        CGImageRelease(litPressed);
        CGImageRelease(left);
        pump();
    }
    [window close];
}

/* The search field: rounded corners, a magnifier, the clear button only with text, the EDIT between them; 1x and 2x */
static void test_search_field_is_rounded_with_magnifier_and_clear_button(void) {
    NSWindow *window = new_window(300, 100);
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    place(window, search, 10, 40, 200, 24);
    pump();
    _CRWin32Control *peer = (_CRWin32Control *)peer_of(search);
    uint32_t back = rgb_px(_crb_theme()->windowBackground), face = rgb_px(_crb_theme()->viewBackground);
    ASSERT_TRUE(back != face);
    int shown = 0;
    for (int withText = 0; withText < 2; withText++) {
        search.stringValue = withText ? @"night" : @"";
        pump();
        for (int scale = 1; scale <= 2; scale++) {
            CGImageRef picture = painted(200, 24, scale, ^(CGContextRef c) {
                [peer paintSearchFrame:c width:200 height:24 focused:NO];
            });
            int w = 200 * scale, h = 24 * scale;
            ASSERT_EQ(image_px(picture, 0, 0), back);
            ASSERT_EQ(image_px(picture, w - 1, 0), back);
            ASSERT_EQ(image_px(picture, 0, h - 1), back);
            ASSERT_EQ(image_px(picture, w - 1, h - 1), back);
            ASSERT_EQ(image_px(picture, 7 * scale, 0) != back, 1); /* the top edge starts 7 pt in: its frame */
            ASSERT_EQ(image_px(picture, 100 * scale, h / 2), face);
            /* the magnifier: ink in the first 24 pt */
            int ink = 0, clear = 0;
            for (int y = 4 * scale; y < h - 4 * scale; y++) {
                for (int x = 6 * scale; x < 22 * scale; x++) ink += image_px(picture, x, y) != face;
                for (int x = w - 22 * scale; x < w - 4 * scale; x++) clear += image_px(picture, x, y) != face;
            }
            ASSERT_TRUE(ink > 8 * scale);
            if (withText) ASSERT_TRUE(clear > 40 * scale);
            else ASSERT_EQ(clear, 0);
            CGImageRelease(picture);
            shown++;
        }
    }
    ASSERT_EQ(shown, 4);
    /* the EDIT sits between the magnifier and the clear button, in the middle of the height */
    HWND hwnd = native_of(search);
    double scale = window.backingScaleFactor;
    RECT outer, client;
    GetWindowRect(hwnd, &outer);
    GetClientRect(hwnd, &client);
    MapWindowPoints(hwnd, NULL, (POINT *)&client, 2);
    ASSERT_DOUBLE_EQ(client.left - outer.left, 24 * scale, 1);
    ASSERT_DOUBLE_EQ(outer.right - client.right, 24 * scale, 1);
    ASSERT_TRUE(client.top - outer.top > 0 && outer.bottom - client.bottom > 0);
    /* the clear button empties the field */
    ASSERT_EQ(search.stringValue.length, 5);
    POINT at = { outer.right - outer.left - (int)(10 * scale), (outer.bottom - outer.top) / 2 };
    POINT in_client = at;
    in_client.x += outer.left;
    in_client.y += outer.top;
    ScreenToClient(hwnd, &in_client);
    SendMessageW(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(in_client.x, in_client.y));
    SendMessageW(hwnd, WM_LBUTTONUP, 0, MAKELPARAM(in_client.x, in_client.y));
    pump();
    ASSERT_EQ(search.stringValue.length, 0);
    [window close];
}

/* A popup button which is taller than the container which holds it (21 pt in 20: as in a sidebar) is not cut
   at the top and the bottom: the closed control keeps all of its frame inside the container */
static void test_popup_in_a_smaller_container_keeps_its_border(void) {
    NSWindow *window = new_window(300, 100);
    NSView *container = [[NSView alloc] initWithFrame:NSZeroRect];
    place(window, container, 10, 40, 200, 20);
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 160, 21) pullsDown:NO];
    [popup addItemsWithTitles:@[ @"Albums", @"Artists" ]];
    [container addSubview:popup];
    [window makeKeyAndOrderFront:nil];
    pump();
    pump();
    HWND hwnd = native_of(popup);
    double scale = window.backingScaleFactor;
    RECT r;
    GetWindowRect(hwnd, &r);
    MapWindowPoints(NULL, _cr_win32_window_hwnd(window), (POINT *)&r, 2);
    int closed = (int)SendMessageW(hwnd, CB_GETITEMHEIGHT, (WPARAM)-1, 0) + 6;
    (void)scale;
    /* the closed control is a little taller than its frame (the system's own minimum): it is centred on the frame, and
       the container's clip cuts none of it: what the window shows (its region, if it has one) is all of it */
    HRGN region = CreateRectRgn(0, 0, 0, 0);
    if (GetWindowRgn(hwnd, region) != ERROR) {
        RECT part;
        GetRgnBox(region, &part);
        ASSERT_TRUE(part.top <= 0);
        ASSERT_TRUE(part.bottom >= closed);
    }
    DeleteObject(region);
    /* the frame of the control is in its first and last row */
    HDC screen = GetDC(NULL), memory = CreateCompatibleDC(screen);
    HBITMAP bitmap = CreateCompatibleBitmap(screen, r.right - r.left, closed);
    HGDIOBJ old = SelectObject(memory, bitmap);
    PrintWindow(hwnd, memory, 0);
    COLORREF top = GetPixel(memory, (r.right - r.left) / 2, 0), below = GetPixel(memory, (r.right - r.left) / 2, 3);
    COLORREF bottom = GetPixel(memory, (r.right - r.left) / 2, closed - 1);
    COLORREF above = GetPixel(memory, (r.right - r.left) / 2, closed - 4);
    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
    ReleaseDC(NULL, screen);
    ASSERT_TRUE(top != below);
    ASSERT_TRUE(bottom != above);
    [window close];
}

static LRESULT CALLBACK counts_places(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR identifier,
                                      DWORD_PTR data) {
    (void)identifier;
    if (message == WM_WINDOWPOSCHANGING) (*(int *)data)++;
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

/* A layout leaves the controls alone which stay where they are: each of them would be placed and painted again, at every
   step of a window which changes its size */
static void test_layout_leaves_a_control_in_its_place_alone(void) {
    NSWindow *window = new_window(300, 200);
    NSView *box = [[NSView alloc] initWithFrame:NSZeroRect];
    box.clipsToBounds = YES;
    place(window, box, 10, 10, 200, 100);
    NSButton *whole = [NSButton buttonWithTitle:@"Whole" target:nil action:NULL];
    NSButton *cut = [NSButton buttonWithTitle:@"Cut" target:nil action:NULL];
    whole.frame = NSMakeRect(10, 40, 80, 24);
    cut.frame = NSMakeRect(150, 40, 80, 24);
    [box addSubview:whole];
    [box addSubview:cut];
    /* (the system makes it as tall as it likes) */
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(10, 5, 100, 22) pullsDown:NO];
    [popup addItemWithTitle:@"One"];
    [box addSubview:popup];
    pump();
    NSView *buttons[] = { whole, cut, popup };
    int counts[3] = { 0, 0, 0 };
    RECT part[3], box_of;
    for (int i = 0; i < 3; i++) {
        SetWindowSubclass(native_of(buttons[i]), counts_places, 5, (DWORD_PTR)&counts[i]);
        if (GetWindowRgnBox(native_of(buttons[i]), &part[i]) == ERROR) SetRectEmpty(&part[i]);
    }
    ASSERT_TRUE(IsRectEmpty(&part[0]) && !IsRectEmpty(&part[1]));
    _cr_win32_schedule_layout(peer_of(box));
    pump();
    ASSERT_EQ(counts[0], 0);
    ASSERT_EQ(counts[1], 0);
    ASSERT_EQ(counts[2], 0);
    /* another place, another cut, and none */
    whole.frame = NSMakeRect(20, 40, 80, 24);
    cut.frame = NSMakeRect(170, 40, 80, 24);
    pump();
    ASSERT_TRUE(counts[0] > 0 && counts[1] > 0);
    ASSERT_TRUE(GetWindowRgnBox(native_of(cut), &box_of) != ERROR && box_of.right < part[1].right);
    box.frame = NSMakeRect(box.frame.origin.x, box.frame.origin.y, 280, 100);
    pump();
    ASSERT_TRUE(GetWindowRgnBox(native_of(cut), &box_of) == ERROR);
    for (int i = 0; i < 3; i++) RemoveWindowSubclass(native_of(buttons[i]), counts_places, 5);
    [window close];
}

static LRESULT CALLBACK counts_theme_changes(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR identifier,
                                             DWORD_PTR data) {
    (void)identifier;
    if (message == WM_THEMECHANGED) (*(int *)data)++;
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

/* The colour of what is behind a control, as the system asks for it, at a place of the control */
static COLORREF colour_behind(NSView *view, int x, int y) {
    HWND hwnd = native_of(view);
    HDC screen = GetDC(NULL), memory = CreateCompatibleDC(screen);
    HBITMAP bitmap = CreateCompatibleBitmap(screen, x + 1, y + 1);
    HGDIOBJ old = SelectObject(memory, bitmap);
    HBRUSH brush = (HBRUSH)SendMessageW(GetParent(hwnd), WM_CTLCOLORSTATIC, (WPARAM)memory, (LPARAM)hwnd);
    RECT all = { 0, 0, x + 1, y + 1 };
    FillRect(memory, &all, brush);
    COLORREF colour = GetPixel(memory, x, y);
    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
    ReleaseDC(NULL, screen);
    return colour;
}

/* A window which grows step by step shows a control at its lower edge before its picture is as tall. What is behind the
   rest of the control is the window's colour until then. A trackbar asks for that only once: it has to be told when it
   is another one. */
static void test_slider_in_a_growing_window_has_the_background_of_the_window(void) {
    NSWindow *window = new_window(300, 100);
    NSSlider *slider = [NSSlider sliderWithValue:50 minValue:0 maxValue:100 target:nil action:NULL];
    slider.autoresizingMask = NSViewMinYMargin; /* (stays at its distance from the top) */
    place(window, slider, 10, -14, 200, 24);
    [window orderFront:nil];
    pump();
    COLORREF wanted = colour_behind(slider, 100, 2);
    ASSERT_TRUE(wanted != 0);
    ASSERT_EQ(colour_behind(slider, 100, 20), wanted);

    int asked = 0;
    SetWindowSubclass(native_of(slider), counts_theme_changes, 6, (DWORD_PTR)&asked);
    [window setContentSize:NSMakeSize(300, 200)];
    pump();
    ASSERT_DOUBLE_EQ(slider.frame.origin.y, 86, 0.01);
    ASSERT_EQ(colour_behind(slider, 100, 20), wanted);
    ASSERT_TRUE(asked > 0);
    /* and nothing for a paint which changes nothing there */
    asked = 0;
    _cr_win32_view_repaint(peer_of(window.contentView));
    pump();
    ASSERT_EQ(asked, 0);
    /* another colour behind it */
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 70, 300, 60)];
    box.boxType = NSBoxCustom;
    box.borderWidth = 0;
    box.fillColor = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
    [window.contentView addSubview:box positioned:NSWindowBelow relativeTo:slider];
    pump();
    ASSERT_EQ(colour_behind(slider, 100, 20), RGB(255, 0, 0));
    ASSERT_TRUE(asked > 0);
    RemoveWindowSubclass(native_of(slider), counts_theme_changes, 6);
    [window close];
}

void run_win32_control_tests(void) {
    [NSApplication sharedApplication];
    /* (each with a pool of its own, so that what it made goes away right after it) */
#define RUN_AND_DRAIN(f) \
    @autoreleasepool { RUN_TEST(f); } \
    pump()
    RUN_AND_DRAIN(test_push_button);
    RUN_AND_DRAIN(test_default_button_and_borderless);
    RUN_AND_DRAIN(test_check_box_and_radio_buttons);
    RUN_AND_DRAIN(test_title_which_is_not_shown_is_annotated);
    RUN_AND_DRAIN(test_check_box_without_its_title_keeps_its_name);
    RUN_AND_DRAIN(test_check_box_title_breaks_into_lines);
    RUN_AND_DRAIN(test_button_type_change_sends_no_action);
    RUN_AND_DRAIN(test_button_type_change_keeps_the_button_in_place);
    RUN_AND_DRAIN(test_popup_button);
    RUN_AND_DRAIN(test_popup_button_menu_items);
    RUN_AND_DRAIN(test_slider);
    RUN_AND_DRAIN(test_the_control_size_of_a_slider);
    RUN_AND_DRAIN(test_label);
    RUN_AND_DRAIN(test_text_field);
    RUN_AND_DRAIN(test_search_field_and_tab);
    RUN_AND_DRAIN(test_text_color);
    RUN_AND_DRAIN(test_segmented_control);
    RUN_AND_DRAIN(test_rounded_segmented_control);
    RUN_AND_DRAIN(test_one_segment_is_rounded_on_both_sides);
    RUN_AND_DRAIN(test_small_square_segmented_control_stays_square);
    RUN_AND_DRAIN(test_owner_drawn_buttons_are_lit_under_the_pointer);
    RUN_AND_DRAIN(test_search_field_is_rounded_with_magnifier_and_clear_button);
    RUN_AND_DRAIN(test_popup_in_a_smaller_container_keeps_its_border);
    RUN_AND_DRAIN(test_color_well);
    RUN_AND_DRAIN(test_separator_spinner_and_image_view);
    RUN_AND_DRAIN(test_clipping_hiding_and_moving);
    RUN_AND_DRAIN(test_layout_leaves_a_control_in_its_place_alone);
    RUN_AND_DRAIN(test_slider_in_a_growing_window_has_the_background_of_the_window);
    RUN_AND_DRAIN(test_toolbar_selection);
}

#endif /* _WIN32 */
