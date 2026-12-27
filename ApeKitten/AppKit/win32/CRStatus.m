/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Status items on Windows (NSStatusBar.m, backend/_crb_status.h): icons in the notification area of the taskbar. Their
 * messages go to a window which is never shown. It is an ordinary one and not a message only window, which would not hear
 * what the system tells every window: that the taskbar was made anew, and that the scale changed.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../_CRMenus.h"
#import "../_CRModernMenu.h"
#import "../_CRModernMenuController.h"
#import "../backend/_crb_status.h"
#include <shellapi.h>
#include <shellscalingapi.h>
#include <stdlib.h>
#include <wchar.h>
#undef interface /* (a macro of the system's headers) */

struct _CRStatusPeerStruct {
    CRStatusPeer next;
    __unsafe_unretained NSStatusItem *item;
    UINT number;
    CGImageRef image; /* retained, NULL: the icon of the program */
    HICON icon;
    int iconSize; /* in pixels, 0: the icon has to be made */
    WCHAR tip[128];
    BOOL wanted, shown;
    BOOL secondClick; /* of a double click, which counts as one click */
    DWORD keyTime;    /* of the last NIN_KEYSELECT, which Return sends twice */
};

static CRStatusPeer g_peers;
static HWND g_window;
static UINT g_taskbarCreated;

static WINBOOL _cr_notify_icon(DWORD message, void *data) {
    return Shell_NotifyIconW(message, data);
}

WINBOOL (*_cr_win32_notify_icon)(DWORD message, void *data) = _cr_notify_icon;

static HRESULT _cr_notify_icon_rect(const void *icon, RECT *rect) {
    return Shell_NotifyIconGetRect(icon, rect);
}

HRESULT (*_cr_win32_notify_icon_rect)(const void *icon, RECT *rect) = _cr_notify_icon_rect;

/* A modern menu needs a window it belongs to, which is there and is the active one. This one shows nothing, and is none of
   the program's windows. */
@interface _CRStatusMenuOwner : NSWindow
@end

@implementation _CRStatusMenuOwner
- (BOOL)_crIsListed { return NO; }
- (BOOL)_crKeepsApplicationOpen { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
- (CRWindowPeer)_crCreatePeerOfSize:(NSSize)size {
    return _cr_win32_popup_peer_create((__bridge void *)self, size, YES, nil);
}
@end

/* --- The icon --- */

/* The taskbar which has the icons is on the primary monitor */
static int _cr_icon_size(void) {
    POINT origin = { 0, 0 };
    UINT x = 0, y = 0;
    if (FAILED(GetDpiForMonitor(MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY), MDT_EFFECTIVE_DPI, &x, &y)) || !x) x = 96;
    return GetSystemMetricsForDpi(SM_CXSMICON, x);
}

static NOTIFYICONDATAW _cr_data(CRStatusPeer peer, UINT flags) {
    NOTIFYICONDATAW data = { .cbSize = sizeof(data), .hWnd = g_window, .uID = peer->number, .uFlags = flags,
                             .uCallbackMessage = CR_WM_STATUS, .hIcon = peer->icon };
    wcscpy(data.szTip, peer->tip);
    return data;
}

/* Makes the icon if there is none of the right size; YES if it is another one now */
static BOOL _cr_update_icon(CRStatusPeer peer, HICON *old) {
    int size = _cr_icon_size();
    *old = NULL;
    if (peer->iconSize == size) return NO;
    *old = peer->icon;
    peer->icon = peer->image ? _cr_win32_icon_of_image(peer->image, size, size) : _cr_win32_icon_of_program(size, size);
    if (!peer->icon) {
        /* (LoadIcon's is shared, a copy can be destroyed as the others) */
        HICON shared = LoadIconW(NULL, MAKEINTRESOURCEW(32512)); /* IDI_APPLICATION */
        peer->icon = CopyImage(shared, IMAGE_ICON, size, size, 0);
    }
    peer->iconSize = size;
    return YES;
}

static void _cr_refresh_icon(CRStatusPeer peer) {
    HICON old;
    if (!_cr_update_icon(peer, &old)) return;
    if (peer->shown) {
        NOTIFYICONDATAW data = _cr_data(peer, NIF_ICON);
        _cr_win32_notify_icon(NIM_MODIFY, &data);
    }
    if (old) DestroyIcon(old);
}

static void _cr_add(CRStatusPeer peer) {
    _cr_refresh_icon(peer);
    NOTIFYICONDATAW data = _cr_data(peer, NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP);
    peer->shown = _cr_win32_notify_icon(NIM_ADD, &data) != 0;
    if (!peer->shown) return; /* (no taskbar now: it tells when it comes) */
    data.uVersion = NOTIFYICON_VERSION_4;
    _cr_win32_notify_icon(NIM_SETVERSION, &data);
}

static void _cr_remove(CRStatusPeer peer) {
    NOTIFYICONDATAW data = _cr_data(peer, 0);
    _cr_win32_notify_icon(NIM_DELETE, &data);
    peer->shown = NO;
}

/* --- Clicks --- */

/* Where the icon is on the screen; NO if the system does not tell */
static BOOL _cr_icon_rect(CRStatusPeer peer, RECT *rect) {
    NOTIFYICONIDENTIFIER icon = { .cbSize = sizeof(icon), .hWnd = g_window, .uID = peer->number };
    return SUCCEEDED(_cr_win32_notify_icon_rect(&icon, rect)) && !IsRectEmpty(rect);
}

/* Runs the menu as a modern one, beside the icon: above or below it, in the part of the screen which the taskbar leaves
   free, so beside a taskbar at any edge. NO: it was not shown. */
static BOOL _cr_run_modern_menu(NSMenu *menu, const RECT *icon, BOOL byKeyboard) {
    _CRStatusMenuOwner *owner = [[_CRStatusMenuOwner alloc] initWithContentRect:NSMakeRect(0, 0, 1, 1)
                                                                      styleMask:NSWindowStyleMaskBorderless
                                                                        backing:NSBackingStoreBuffered
                                                                          defer:NO];
    owner.releasedWhenClosed = NO;
    _CRWin32Window *w = _cr_win32_window_peer(owner);
    if (!w || !w->hwnd) return NO;
    HWND hwnd = w->hwnd;
    SetWindowPos(hwnd, NULL, icon->left, icon->top, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    /* As the system asks for with every menu of an icon: a press elsewhere closes it because this window is no longer the
       active one then */
    SetForegroundWindow(hwnd);
    NSView *view = owner.contentView;
    double scale = _cr_win32_window_scale(w);
    CGFloat width = (icon->right - icon->left) / scale, height = (icon->bottom - icon->top) / scale;
    /* (from the top left corner of the window, which is no larger than a point) */
    CGFloat y = view.isFlipped ? 0 : view.bounds.size.height - height;
    _CRModernMenuOpening opening = { CRPopupSideBelow, 0, byKeyboard, 0.0, 0 };
    BOOL shown = _CRModernMenuRun(menu, view, NSMakeRect(0, y, width, height), opening);
    /* Another window of the program does not come forward because this one goes */
    if (GetForegroundWindow() == hwnd) SetForegroundWindow(g_window);
    if (w->hwnd) ShowWindow(w->hwnd, SW_HIDE);
    return shown;
}

static void _cr_open_menu(CRStatusPeer peer, NSStatusItem *item, POINT point, BOOL byKeyboard) {
    NSMenu *menu = _CRStatusItemMenu(item);
    if (!menu) return;
    if (_CRModernMenusInUse()) {
        RECT icon;
        if (!_cr_icon_rect(peer, &icon)) SetRect(&icon, point.x, point.y, point.x, point.y);
        __block BOOL shown = NO;
        _CRContextMenuRun(menu, ^{ shown = menu.numberOfItems == 0 || _cr_run_modern_menu(menu, &icon, byKeyboard); });
        if (shown) return;
    }
    /* without this and the message after it the menu stays open when the user clicks elsewhere */
    SetForegroundWindow(g_window);
    _cr_win32_menu_popup_at(menu, g_window, point);
    if (g_window) PostMessageW(g_window, WM_NULL, 0, 0);
}

static void _cr_clicked(CRStatusPeer peer, UINT event, POINT point) {
    NSStatusItem *item = peer->item; /* kept: an action may remove it */
    BOOL primary = NO;
    switch (event) {
        case WM_LBUTTONDBLCLK:
            peer->secondClick = YES;
            return;
        case NIN_SELECT:
            if (peer->secondClick) {
                peer->secondClick = NO;
                return;
            }
            primary = YES;
            break;
        case NIN_KEYSELECT: {
            DWORD now = GetTickCount();
            BOOL again = peer->keyTime && now - peer->keyTime < 200;
            peer->keyTime = now ?: 1;
            if (again) return;
            primary = YES;
            break;
        }
        case WM_MBUTTONUP:
        case WM_CONTEXTMENU:
            break;
        default:
            return;
    }
    /* a question is open: it comes forward, as with a click on a window which is blocked */
    NSWindow *modal = _CRModalWindow();
    HWND front = _cr_win32_alert_window() ?: (modal ? _cr_win32_window_hwnd(modal) : NULL);
    if (front) {
        SetForegroundWindow(front);
        return;
    }
    if (event == WM_CONTEXTMENU) {
        _cr_open_menu(peer, item, point, NO);
        return;
    }
    BOOL sent = _CRStatusItemClicked(item, primary ? CRButtonPrimary : CRButtonMiddle, 1, _cr_win32_modifiers());
    if (!sent && primary) _cr_open_menu(peer, item, point, event == NIN_KEYSELECT);
}

static LRESULT CALLBACK _cr_status_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    @autoreleasepool {
        if (message == CR_WM_STATUS) {
            POINT point = { (short)LOWORD(wparam), (short)HIWORD(wparam) };
            for (CRStatusPeer peer = g_peers; peer; peer = peer->next) {
                if (peer->number != HIWORD(lparam)) continue;
                _cr_clicked(peer, LOWORD(lparam), point);
                break; /* (the list may be another one now) */
            }
            return 0;
        }
        if (message == g_taskbarCreated && g_taskbarCreated) {
            for (CRStatusPeer peer = g_peers; peer; peer = peer->next) {
                if (!peer->wanted) continue;
                _cr_remove(peer); /* (the taskbar also says so when it kept the icons, as after a change of the scale) */
                _cr_add(peer);
            }
            return 0;
        }
        switch (message) {
            case WM_INITMENUPOPUP:
                if (!HIWORD(lparam)) _cr_win32_menu_will_open(nil, (HMENU)wparam);
                return 0;
            case WM_UNINITMENUPOPUP:
                _cr_win32_menu_did_close((HMENU)wparam);
                return 0;
            case WM_DISPLAYCHANGE:
            case WM_DPICHANGED:
            case WM_SETTINGCHANGE:
                for (CRStatusPeer peer = g_peers; peer; peer = peer->next) _cr_refresh_icon(peer);
                break;
        }
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
}

static BOOL _cr_make_window(void) {
    if (g_window) return YES;
    static ATOM atom;
    if (!atom) {
        WNDCLASSW cls = { 0 };
        cls.lpfnWndProc = _cr_status_proc;
        cls.hInstance = GetModuleHandleW(NULL);
        cls.lpszClassName = CR_STATUS_WINDOW_CLASS;
        atom = RegisterClassW(&cls);
        g_taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    }
    g_window = CreateWindowExW(WS_EX_TOOLWINDOW, CR_STATUS_WINDOW_CLASS, L"", WS_POPUP, 0, 0, 0, 0, NULL, NULL,
                               GetModuleHandleW(NULL), NULL);
    /* (a program with more rights than the taskbar would not get the message) */
    if (g_window) ChangeWindowMessageFilterEx(g_window, g_taskbarCreated, MSGFLT_ALLOW, NULL);
    return g_window != NULL;
}

/* --- The interface --- */

CRStatusPeer _crb_status_create(NSStatusItem *item) {
    static UINT last;
    if (!_cr_make_window()) return NULL;
    CRStatusPeer peer = calloc(1, sizeof(*peer));
    if (!peer) return NULL;
    last = last % 0xFFFF + 1; /* (the messages have 16 bits for it) */
    peer->item = item;
    peer->number = last;
    peer->next = g_peers;
    g_peers = peer;
    return peer;
}

void _crb_status_destroy(CRStatusPeer peer) {
    if (peer->shown) _cr_remove(peer);
    for (CRStatusPeer *at = &g_peers; *at; at = &(*at)->next) {
        if (*at != peer) continue;
        *at = peer->next;
        break;
    }
    if (peer->icon) DestroyIcon(peer->icon);
    if (peer->image) CGImageRelease(peer->image);
    free(peer);
}

void _crb_status_set_image(CRStatusPeer peer, CGImageRef image) {
    if (image == peer->image) return;
    if (image) CGImageRetain(image);
    if (peer->image) CGImageRelease(peer->image);
    peer->image = image;
    peer->iconSize = 0;
    if (peer->shown) _cr_refresh_icon(peer);
}

void _crb_status_set_tooltip(CRStatusPeer peer, NSString *text) {
    WCHAR *wide = _cr_win32_wstring(text);
    WCHAR tip[128] = { 0 };
    if (wide) {
        size_t length = wcslen(wide);
        if (length > 127) {
            length = 127;
            wide[126] = 0x2026; /* an ellipsis */
            if (IS_HIGH_SURROGATE(wide[125])) {
                wide[125] = 0x2026;
                length = 126;
            }
        }
        wmemcpy(tip, wide, length);
        free(wide);
    }
    if (wcscmp(tip, peer->tip) == 0) return;
    wcscpy(peer->tip, tip);
    if (!peer->shown) return;
    NOTIFYICONDATAW data = _cr_data(peer, NIF_TIP | NIF_SHOWTIP);
    _cr_win32_notify_icon(NIM_MODIFY, &data);
}

void _crb_status_set_shown(CRStatusPeer peer, BOOL shown) {
    peer->wanted = shown;
    if (shown && !peer->shown) _cr_add(peer);
    else if (!shown && peer->shown) _cr_remove(peer);
}

/* (the taskbar may have ended without a word) */
BOOL _crb_status_is_shown(CRStatusPeer peer) {
    if (!peer->shown) return NO;
    NOTIFYICONDATAW data = _cr_data(peer, NIF_TIP | NIF_SHOWTIP);
    peer->shown = _cr_win32_notify_icon(NIM_MODIFY, &data) != 0;
    return peer->shown;
}

#endif /* _WIN32 */
