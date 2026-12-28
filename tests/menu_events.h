/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The user of a test of the modern menus: the pointer, the keyboard and the loop, as events of the toolkit (GTK) or
 * messages of the system (Windows). Everything but menu_pump() is handled when the call returns. Points are those of a view
 * or window with Y down.
 */
#ifndef APEKITTEN_TEST_MENU_EVENTS_H
#define APEKITTEN_TEST_MENU_EVENTS_H

#import "render_view.h"
#ifdef _WIN32
#include "win32/quiet_pump.h"
#endif

#if defined(_WIN32) || CR_GTK == 3
#define HAS_POPUPS 1
#endif

/* A letter or digit stands for itself */
typedef enum {
    UserKeyDown = 1,
    UserKeyUp,
    UserKeyLeft,
    UserKeyRight,
    UserKeyReturn,
    UserKeyEscape,
    UserKeyF10,
    UserKeyEnd,
    UserKeyTab,
    UserKeyBackspace,
    UserKeyMenu,
} UserKey;

typedef enum { MOVE, DOWN, UP } Act;

#ifdef _WIN32

static inline void menu_pump(void) { cr_test_pump_until_quiet(60); }

/* The client area's origin on the screen */
static inline void window_origin(NSWindow *window, int *x, int *y) {
    POINT at = { 0, 0 };
    ClientToScreen(_cr_win32_window_hwnd(window), &at);
    *x = at.x;
    *y = at.y;
}

static inline BOOL has_native_menu_bar(NSWindow *window) { return GetMenu(_cr_win32_window_hwnd(window)) != NULL; }

/* The system sends the pointer to the window which has the capture, else to the one below it */
static inline HWND user_target(NSView *view, NSPoint at, POINT *client) {
    HWND own = _cr_win32_window_hwnd(view.window), to = GetCapture() ?: own;
    double scale = view.window.backingScaleFactor;
    int x = 0, y = 0;
    _cr_win32_view_origin(_cr_win32_view([view _peer]), &x, &y);
    client->x = (LONG)((x + at.x) * scale);
    client->y = (LONG)((y + at.y) * scale);
    MapWindowPoints(own, to, client, 1);
    return to;
}

/* button: 1 or 3; of a move, 0: none is down */
static inline void user_act(NSView *view, NSPoint at, Act act, unsigned button) {
    POINT p;
    HWND to = user_target(view, at, &p);
    WPARAM held = button == 1 ? MK_LBUTTON : button == 3 ? MK_RBUTTON : 0;
    UINT message = act == MOVE ? WM_MOUSEMOVE : act == DOWN ? (button == 3 ? WM_RBUTTONDOWN : WM_LBUTTONDOWN)
                                                            : (button == 3 ? WM_RBUTTONUP : WM_LBUTTONUP);
    SendMessageW(to, message, act == UP ? 0 : held, MAKELPARAM(p.x, p.y));
}

/* Steps of the wheel towards the user, or away from them */
static inline void user_scroll_by(NSView *view, NSPoint at, int steps) {
    POINT p;
    HWND to = user_target(view, at, &p);
    ClientToScreen(to, &p);
    SendMessageW(to, WM_MOUSEWHEEL, MAKEWPARAM(0, (WORD)(SHORT)(-steps * WHEEL_DELTA)), MAKELPARAM(p.x, p.y));
}

static inline void user_scroll(NSView *view, NSPoint at) { user_scroll_by(view, at, 1); }

/* The keys held, as GetKeyState sees them */
static inline void user_hold(NSEventModifierFlags flags) {
    BYTE state[256] = { 0 };
    if (flags & NSEventModifierFlagControl) state[VK_CONTROL] = state[VK_LCONTROL] = 0x80;
    if (flags & NSEventModifierFlagShift) state[VK_SHIFT] = state[VK_LSHIFT] = 0x80;
    if (flags & NSEventModifierFlagOption) state[VK_MENU] = state[VK_LMENU] = 0x80;
    SetKeyboardState(state);
}

static inline void user_send_key(NSWindow *window, UINT vk, BOOL press, BOOL system) {
    HWND hwnd = _cr_win32_window_hwnd(window), focus = GetFocus();
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW(vk, MAPVK_VK_TO_VSC) << 16);
    if ((vk >= VK_PRIOR && vk <= VK_DOWN) || vk == VK_APPS) lparam |= (LPARAM)KF_EXTENDED << 16;
    if (system && vk != VK_F10) lparam |= (LPARAM)KF_ALTDOWN << 16; /* (F10 is a system key without Alt too) */
    UINT message = press ? (system ? WM_SYSKEYDOWN : WM_KEYDOWN) : (system ? WM_SYSKEYUP : WM_KEYUP);
    SendMessageW(focus && IsChild(hwnd, focus) ? focus : hwnd, message, vk, press ? lparam : lparam | (LPARAM)0xC0000000);
}

/* Press and release */
static inline void user_key(NSWindow *window, int key, NSEventModifierFlags flags) {
    static const UINT named[] = { 0, VK_DOWN, VK_UP, VK_LEFT, VK_RIGHT, VK_RETURN, VK_ESCAPE, VK_F10, VK_END, VK_TAB, VK_BACK,
                                  VK_APPS };
    UINT vk = key < 32 ? named[key] : key >= 'a' && key <= 'z' ? (UINT)(key - 'a' + 'A') : (UINT)key;
    BOOL system = vk == VK_F10 || ((flags & NSEventModifierFlagOption) && !(flags & NSEventModifierFlagControl));
    user_hold(flags);
    user_send_key(window, vk, YES, system);
    user_send_key(window, vk, NO, system);
    user_hold(0);
}

/* The key of a letter, a digit or a space, with the character which the system makes of it */
static inline void user_type(NSWindow *window, char letter) {
    HWND hwnd = _cr_win32_window_hwnd(window), focus = GetFocus();
    PostMessageW(focus && IsChild(hwnd, focus) ? focus : hwnd, WM_CHAR, (WPARAM)letter, 1);
    user_key(window, letter, 0);
}

/* The Alt key goes down or up alone. (The other keys leave it as if it was not held.) */
static inline void user_alt(NSWindow *window, BOOL press) {
    user_hold(press ? NSEventModifierFlagOption : 0);
    user_send_key(window, VK_MENU, press, YES);
}

#else

static inline void menu_pump(void) {
    for (int i = 0; i < 20; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

static inline BOOL has_native_menu_bar(NSWindow *window) {
    return _cr_gtk_test_find([window _gtkWindowWidget], _CR_TEST_MENU_BAR) != NULL;
}

#ifdef HAS_POPUPS

static inline void window_origin(NSWindow *window, int *x, int *y) {
    gdk_window_get_origin(gtk_widget_get_window([window _gtkWindowWidget]), x, y);
}

static inline void user_act(NSView *view, NSPoint at, Act act, unsigned button) {
    GtkWidget *w = [view _gtkWidget];
    if (act == MOVE) _cr_gtk_test_motion(w, at.x, at.y, button ? GDK_BUTTON1_MASK : 0);
    else if (act == DOWN) _cr_gtk_test_press(w, at.x, at.y, button, 1, 0);
    else _cr_gtk_test_release(w, at.x, at.y, button, 0);
}

static inline void user_scroll_by(NSView *view, NSPoint at, int steps) {
    _cr_gtk_test_scroll([view _gtkWidget], at.x, at.y, 0, steps);
}

static inline void user_scroll(NSView *view, NSPoint at) { user_scroll_by(view, at, 1); }

static inline void user_key(NSWindow *window, int key, NSEventModifierFlags flags) {
    static const guint named[] = { 0, GDK_KEY_Down, GDK_KEY_Up, GDK_KEY_Left, GDK_KEY_Right, GDK_KEY_Return, GDK_KEY_Escape,
                                   GDK_KEY_F10, GDK_KEY_End, GDK_KEY_Tab, GDK_KEY_BackSpace, GDK_KEY_Menu };
    guint state = (flags & NSEventModifierFlagControl ? GDK_CONTROL_MASK : 0) |
                  (flags & NSEventModifierFlagShift ? GDK_SHIFT_MASK : 0) |
                  (flags & NSEventModifierFlagOption ? GDK_MOD1_MASK : 0);
    _cr_gtk_test_window_key([window _gtkWindowWidget], key < 32 ? named[key] : (guint)key, 0, state);
}

static inline void user_type(NSWindow *window, char letter) { user_key(window, letter, 0); }

static inline void user_alt(NSWindow *window, BOOL press) {
    _cr_gtk_test_send_key([window _gtkWindowWidget], press ? GDK_KEY_PRESS : GDK_KEY_RELEASE, GDK_KEY_Alt_L,
                          press ? 0 : GDK_MOD1_MASK);
}
#endif /* HAS_POPUPS */

#endif /* _WIN32 */

#endif /* APEKITTEN_TEST_MENU_EVENTS_H */
