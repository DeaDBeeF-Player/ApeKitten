/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The system's controls in the dark theme. They have no documented dark look: a check box draws its text black whatever its
 * parent answers to WM_CTLCOLORSTATIC, and push buttons, combo boxes, tabs, trackbars and progress bars are light. So
 * in the dark theme what such a control shows is painted here, from the state which it tells (BM_GETCHECK,
 * TBM_GETTHUMBRECT...), in the way of the owner drawn buttons. All else is the control's still: its style, its
 * keys, its notifications, what it tells a screen reader. In the light theme, and with a high contrast scheme (whose
 * colours the system's controls know), nothing here does anything, but that scroll bars have the look of the Explorer in
 * the light theme too.
 *
 * What only the system can paint (the list of a combo box with its scroll bar, tool tips) is given the dark look of the
 * Explorer with SetWindowTheme. The function is documented, the name of that look is not: where the system does not
 * know the name, the window keeps the light look.
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../backend/_crb_theme.h"
#import "../backend/_crb_drawing.h"
#include <dwmapi.h>
#include <math.h>
#include <uxtheme.h>

/* The dark look of the Explorer: not documented by Microsoft (since Windows 10 1809) */
#define CR_DARK_LOOK L"DarkMode_Explorer"

/* The box of a check box or radio button, where its title begins, and what a combo box keeps free for the arrow */
enum { kBoxSize = 13, kTitleLeft = 17, kArrowRoom = 20, kComboTextLeft = 6 };

static long set_window_theme(HWND hwnd, const WCHAR *name) {
    return SetWindowTheme(hwnd, name, NULL);
}

long (*_cr_win32_set_window_theme)(HWND hwnd, const WCHAR *name) = set_window_theme;

/* --- The look the system paints --- */

/* Only a change is told: a window which was never dark is left alone */
void _cr_win32_give_dark_look(HWND hwnd, BOOL *given) {
    BOOL wanted = _cr_win32_dark_controls();
    if (!hwnd || *given == wanted) return;
    *given = wanted;
    _cr_win32_set_window_theme(hwnd, wanted ? CR_DARK_LOOK : NULL);
}

/* 0: the usual look, for a high contrast scheme */
void _cr_win32_give_scroller_look(HWND hwnd, int *given) {
    static const WCHAR *const looks[] = { NULL, L"Explorer", CR_DARK_LOOK };
    int wanted = _cr_win32_dark_controls() ? 2 : _cr_system_high_contrast() ? 0 : 1;
    if (!hwnd || *given == wanted) return;
    *given = wanted;
    _cr_win32_set_window_theme(hwnd, looks[wanted]);
}

static BOOL is_combo(_CRWin32Control *peer) {
    return peer->nativeKind == _CRNativeCombo;
}

void _cr_win32_native_update_look(_CRWin32Control *peer) {
    if (!peer->hwnd) return;
    if (peer->tipControl) _cr_win32_give_dark_look(peer->tipControl, &peer->tipDark);
    if (peer->nativeKind == _CRNativeScroller) _cr_win32_give_scroller_look(peer->hwnd, &peer->scrollerLook);
    BOOL dark = _cr_win32_dark_controls();
    if (peer->dark == dark) return;
    peer->dark = dark;
    if (is_combo(peer)) {
        COMBOBOXINFO info = { .cbSize = sizeof(info) };
        if (GetComboBoxInfo(peer->hwnd, &info)) _cr_win32_set_window_theme(info.hwndList, dark ? CR_DARK_LOOK : NULL);
    }
    if (peer->nativeKind == _CRNativeSlider) peer->keepsOldBackground = !dark;
    [peer themeChanged];
    RedrawWindow(peer->hwnd, NULL, NULL, RDW_FRAME | RDW_ERASE | RDW_INVALIDATE | RDW_ALLCHILDREN);
}

/* --- Painting --- */

static void set_colour(CGContextRef c, CRThemeRGB rgb, double alpha) {
    CGContextSetRGBFillColor(c, rgb.r, rgb.g, rgb.b, alpha);
    CGContextSetRGBStrokeColor(c, rgb.r, rgb.g, rgb.b, alpha);
}

static void rounded_path(CGContextRef c, CGRect rect, CGFloat radius) {
    CGFloat x0 = rect.origin.x, y0 = rect.origin.y, x1 = x0 + rect.size.width, y1 = y0 + rect.size.height;
    radius = fmin(radius, fmin(rect.size.width, rect.size.height) / 2);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, x0 + radius, y0);
    CGContextAddArc(c, x1 - radius, y0 + radius, radius, -M_PI_2, 0, 0);
    CGContextAddArc(c, x1 - radius, y1 - radius, radius, 0, M_PI_2, 0);
    CGContextAddArc(c, x0 + radius, y1 - radius, radius, M_PI_2, M_PI, 0);
    CGContextAddArc(c, x0 + radius, y0 + radius, radius, M_PI, 3 * M_PI_2, 0);
    CGContextClosePath(c);
}

static void fill_rounded(CGContextRef c, CGRect rect, CGFloat radius, CRThemeRGB rgb, double alpha) {
    rounded_path(c, rect, radius);
    set_colour(c, rgb, alpha);
    CGContextFillPath(c);
}

static void stroke_rounded(CGContextRef c, CGRect rect, CGFloat radius, CRThemeRGB rgb, double alpha) {
    rounded_path(c, rect, radius);
    set_colour(c, rgb, alpha);
    CGContextSetLineWidth(c, 1);
    CGContextStrokePath(c);
}

static void stroke_lines(CGContextRef c, const CGPoint *points, size_t count, CGFloat width) {
    CGContextSetLineWidth(c, width);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, points[0].x, points[0].y);
    for (size_t i = 1; i < count; i++) CGContextAddLineToPoint(c, points[i].x, points[i].y);
    CGContextStrokePath(c);
}

/* The keyboard is in the control, and the user has used it to get there */
static BOOL shows_focus(_CRWin32Control *peer) {
    return GetFocus() == peer->hwnd && !(SendMessageW(peer->hwnd, WM_QUERYUISTATE, 0, 0) & UISF_HIDEFOCUS);
}

/* The face of a push button and of a combo box, that of an owner drawn button with a frame */
static void paint_face(_CRWin32Control *peer, CGContextRef c, CGFloat w, CGFloat h, BOOL pressed, BOOL accented) {
    const CRTheme *theme = _crb_theme();
    CGRect face = CGRectMake(0.5, 0.5, w - 1, h - 1);
    fill_rounded(c, face, 4, theme->viewBackground, 1);
    if (pressed || (peer->darkHot && peer->enabled)) {
        fill_rounded(c, face, 4, theme->windowForeground, pressed ? 0.12 : 0.06);
    }
    stroke_rounded(c, face, 4, accented ? theme->accentBackground : theme->windowForeground, accented ? 1 : 0.25);
}

static void paint_arrow(CGContextRef c, CGFloat w, CGFloat h) {
    CGFloat x = w - kArrowRoom / 2.0 - 1, y = floor(h / 2) + 0.5;
    set_colour(c, _crb_theme()->windowForeground, 0.8);
    stroke_lines(c, (CGPoint[]){ { x - 4, y - 2 }, { x, y + 2 }, { x + 4, y - 2 } }, 3, 1.3);
}

static void paint_mark(_CRWin32Control *peer, CGContextRef c, CGFloat top, BOOL radio) {
    const CRTheme *theme = _crb_theme();
    LRESULT check = SendMessageW(peer->hwnd, BM_GETCHECK, 0, 0);
    BOOL pressed = (SendMessageW(peer->hwnd, BM_GETSTATE, 0, 0) & BST_PUSHED) != 0;
    CGRect box = CGRectMake(0.5, top + 0.5, kBoxSize - 1, kBoxSize - 1);
    CGFloat radius = radio ? kBoxSize / 2.0 : 3;
    BOOL on = check != BST_UNCHECKED;
    fill_rounded(c, box, radius, on ? theme->accentBackground : theme->viewBackground, 1);
    if (pressed || (peer->darkHot && peer->enabled)) {
        fill_rounded(c, box, radius, theme->windowForeground, pressed ? 0.2 : 0.1);
    }
    if (!on) {
        stroke_rounded(c, box, radius, theme->windowForeground, 0.55);
        return;
    }
    set_colour(c, theme->accentForeground, 1);
    if (radio) {
        fill_rounded(c, CGRectMake(4, top + 4, kBoxSize - 8, kBoxSize - 8), kBoxSize, theme->accentForeground, 1);
    } else if (check == BST_INDETERMINATE) {
        stroke_lines(c, (CGPoint[]){ { 3.5, top + 6.5 }, { 9.5, top + 6.5 } }, 2, 1.6);
    } else {
        stroke_lines(c, (CGPoint[]){ { 3, top + 6.6 }, { 5.5, top + 9.1 }, { 10.2, top + 4 } }, 3, 1.6);
    }
}

/* In the coordinates of the control's client area, in points */
static CGRect points_of(RECT r, double scale) {
    return CGRectMake(r.left / scale, r.top / scale, (r.right - r.left) / scale, (r.bottom - r.top) / scale);
}

static void paint_slider(_CRWin32Control *peer, CGContextRef c, CGFloat w, CGFloat h, double scale) {
    const CRTheme *theme = _crb_theme();
    BOOL vertical = (GetWindowLongPtrW(peer->hwnd, GWL_STYLE) & TBS_VERT) != 0;
    RECT track = { 0 }, thumb = { 0 };
    SendMessageW(peer->hwnd, TBM_GETCHANNELRECT, 0, (LPARAM)&track);
    SendMessageW(peer->hwnd, TBM_GETTHUMBRECT, 0, (LPARAM)&thumb);
    /* (the system gives the channel of a vertical trackbar as if it was a horizontal one) */
    if (vertical && track.right - track.left > track.bottom - track.top) {
        track = (RECT){ track.top, track.left, track.bottom, track.right };
    }
    CGRect channel = points_of(track, scale), knob = points_of(thumb, scale);
    if (vertical) {
        channel.origin.x = NSMidX(knob) - 2;
        channel.size.width = 4;
    } else {
        channel.origin.y = NSMidY(knob) - 2;
        channel.size.height = 4;
    }
    fill_rounded(c, channel, 2, theme->windowForeground, 0.3);
    fill_rounded(c, knob, 3, theme->accentBackground, 1);
    BOOL dragged = GetCapture() == peer->hwnd;
    if (peer->enabled && (dragged || peer->darkHot)) {
        fill_rounded(c, knob, 3, theme->windowForeground, dragged ? 0.25 : 0.12);
    }
    if (shows_focus(peer)) stroke_rounded(c, CGRectMake(0.5, 0.5, w - 1, h - 1), 3, theme->accentBackground, 1);
}

static void paint_progress(_CRWin32Control *peer, CGContextRef c, CGFloat w, CGFloat h) {
    const CRTheme *theme = _crb_theme();
    CGRect bar = CGRectMake(0, 0, w, h);
    fill_rounded(c, bar, 3, theme->windowForeground, 0.15);
    if (GetWindowLongPtrW(peer->hwnd, GWL_STYLE) & PBS_MARQUEE) {
        /* a block of a third of the bar, which passes it every two seconds */
        CGFloat block = w / 3;
        bar.origin.x = (GetTickCount64() % 2000) / 2000.0 * (w + block) - block;
        bar.size.width = block;
        CGFloat right = fmin(NSMaxX(bar), w);
        bar.origin.x = fmax(bar.origin.x, 0);
        bar.size.width = right - bar.origin.x;
    } else {
        double low = SendMessageW(peer->hwnd, PBM_GETRANGE, TRUE, 0), high = SendMessageW(peer->hwnd, PBM_GETRANGE, FALSE, 0);
        double at = SendMessageW(peer->hwnd, PBM_GETPOS, 0, 0);
        bar.size.width = high > low ? w * (at - low) / (high - low) : 0;
    }
    if (bar.size.width > 0) fill_rounded(c, bar, 3, theme->accentBackground, 1);
}

static int tab_under_pointer(HWND hwnd) {
    TCHITTESTINFO hit = { { 0, 0 }, 0 };
    if (!GetCursorPos(&hit.pt) || !ScreenToClient(hwnd, &hit.pt)) return -1;
    return (int)SendMessageW(hwnd, TCM_HITTEST, 0, (LPARAM)&hit);
}

static void paint_tabs(_CRWin32Control *peer, CGContextRef c, double scale) {
    const CRTheme *theme = _crb_theme();
    int count = (int)SendMessageW(peer->hwnd, TCM_GETITEMCOUNT, 0, 0);
    int selected = (int)SendMessageW(peer->hwnd, TCM_GETCURSEL, 0, 0);
    for (int i = 0; i < count; i++) {
        RECT r;
        if (!SendMessageW(peer->hwnd, TCM_GETITEMRECT, (WPARAM)i, (LPARAM)&r)) continue;
        CGRect tab = CGRectInset(points_of(r, scale), 0.5, 0.5);
        BOOL hot = peer->darkHot == i + 1 && peer->enabled;
        if (i == selected || hot) fill_rounded(c, tab, 4, theme->windowForeground, i == selected ? 0.14 : 0.06);
        if (i == selected) {
            stroke_rounded(c, tab, 4, theme->windowForeground, 0.25);
            if (shows_focus(peer)) stroke_rounded(c, CGRectInset(tab, 2, 2), 3, theme->accentBackground, 1);
        }
    }
}

/* --- Texts: with GDI, as the control draws them, so that they need the same room --- */

static void draw_text(_CRWin32Control *peer, HDC dc, const WCHAR *text, RECT r, UINT flags) {
    const CRTheme *theme = _crb_theme();
    CRThemeRGB fg = theme->windowForeground, bg = theme->windowBackground;
    double part = peer->enabled ? 1 : 0.45;
#define MIXED(x) (int)((bg.x + (fg.x - bg.x) * part) * 255 + 0.5)
    SetTextColor(dc, RGB(MIXED(r), MIXED(g), MIXED(b)));
#undef MIXED
    SetBkMode(dc, TRANSPARENT);
    HGDIOBJ old = SelectObject(dc, peer->font ? (HGDIOBJ)peer->font : GetStockObject(DEFAULT_GUI_FONT));
    /* the letters for the keyboard are underlined only while it is used */
    if (SendMessageW(peer->hwnd, WM_QUERYUISTATE, 0, 0) & UISF_HIDEACCEL) flags |= DT_HIDEPREFIX;
    DrawTextW(dc, text, -1, &r, flags);
    SelectObject(dc, old);
}

static WCHAR *window_text(HWND hwnd) {
    int length = GetWindowTextLengthW(hwnd);
    WCHAR *text = calloc((size_t)length + 1, sizeof(WCHAR));
    if (text) GetWindowTextW(hwnd, text, length + 1);
    return text;
}

static WCHAR *selected_text(HWND combo) {
    LRESULT i = SendMessageW(combo, CB_GETCURSEL, 0, 0);
    LRESULT length = i == CB_ERR ? CB_ERR : SendMessageW(combo, CB_GETLBTEXTLEN, (WPARAM)i, 0);
    WCHAR *text = length > 0 ? calloc((size_t)length + 1, sizeof(WCHAR)) : NULL;
    if (text) SendMessageW(combo, CB_GETLBTEXT, (WPARAM)i, (LPARAM)text);
    return text;
}

static void draw_tab_labels(_CRWin32Control *peer, HDC dc) {
    int count = (int)SendMessageW(peer->hwnd, TCM_GETITEMCOUNT, 0, 0);
    for (int i = 0; i < count; i++) {
        WCHAR text[256] = { 0 };
        TCITEMW item = { .mask = TCIF_TEXT, .pszText = text, .cchTextMax = 255 };
        RECT r;
        if (!SendMessageW(peer->hwnd, TCM_GETITEMRECT, (WPARAM)i, (LPARAM)&r)) continue;
        SendMessageW(peer->hwnd, TCM_GETITEMW, (WPARAM)i, (LPARAM)&item);
        draw_text(peer, dc, item.pszText ? item.pszText : text, r, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    }
}

/* The title of a check box or radio button: its lines, and where its box is (in points from the top) */
typedef struct {
    WCHAR *text;
    RECT place;
    CGFloat boxTop;
    UINT flags; /* of DrawText */
} CheckTitle;

static CheckTitle check_title(_CRWin32Control *peer, HDC dc, int width, int height, double scale) {
    CheckTitle t = { window_text(peer->hwnd), { 0, 0, 0, 0 }, 0, 0 };
    BOOL top = (GetWindowLongPtrW(peer->hwnd, GWL_STYLE) & BS_VCENTER) == BS_TOP;
    int left = (int)(kTitleLeft * scale + 0.5);
    HGDIOBJ old = SelectObject(dc, peer->font ? (HGDIOBJ)peer->font : GetStockObject(DEFAULT_GUI_FONT));
    RECT r = { 0, 0, width - left, 0 };
    t.flags = DT_LEFT | (GetWindowLongPtrW(peer->hwnd, GWL_STYLE) & BS_MULTILINE ? DT_WORDBREAK : DT_SINGLELINE);
    if (t.text && t.text[0]) DrawTextW(dc, t.text, -1, &r, DT_CALCRECT | t.flags);
    TEXTMETRICW metrics = { 0 };
    GetTextMetricsW(dc, &metrics);
    SelectObject(dc, old);
    int y = top ? (int)(scale + 0.5) : (height - r.bottom) / 2;
    OffsetRect(&r, left, y);
    t.place = r;
    t.boxTop = top ? floor((y + metrics.tmHeight / 2.0) / scale - kBoxSize / 2.0) : floor((height / scale - kBoxSize) / 2);
    if (t.boxTop < 0) t.boxTop = 0;
    return t;
}

/* --- A control --- */

static BOOL paints_dark(_CRWin32Control *peer) {
    return peer->dark && peer->nativeKind != _CRNativeOther && peer->nativeKind != _CRNativeScroller && !peer->ownerDrawn;
}

/* All of the control's window into `dc`, whose origin is that of the client area or (frame) that of the window */
static void paint_control(_CRWin32Control *peer, HDC target, BOOL frame) {
    HWND hwnd = peer->hwnd;
    RECT window, client;
    GetWindowRect(hwnd, &window);
    GetClientRect(hwnd, &client);
    MapWindowPoints(hwnd, NULL, (POINT *)&client, 2);
    int width = window.right - window.left, height = window.bottom - window.top;
    int inX = client.left - window.left, inY = client.top - window.top;
    /* (the window of a combo box may include its list) */
    if (is_combo(peer)) {
        int closed = (int)SendMessageW(hwnd, CB_GETITEMHEIGHT, (WPARAM)-1, 0) + 6;
        if (height > closed) height = closed;
    }
    if (width <= 0 || height <= 0) return;
    double scale = peer->fontScale > 0 ? peer->fontScale : 1;
    HDC dc = CreateCompatibleDC(target);
    HBITMAP bitmap = CreateCompatibleBitmap(target, width, height);
    HGDIOBJ old = SelectObject(dc, bitmap);
    LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE), type = style & BS_TYPEMASK;
    BOOL radio = type == BS_RADIOBUTTON || type == BS_AUTORADIOBUTTON;
    BOOL check = radio || type == BS_CHECKBOX || type == BS_AUTOCHECKBOX || type == BS_3STATE || type == BS_AUTO3STATE;
    BOOL listOnly = (style & 3) == CBS_DROPDOWNLIST;
    CheckTitle title = { 0 };
    if (peer->nativeKind == _CRNativeButton && check) title = check_title(peer, dc, width, height, scale);
    [peer paintWindowRectInto:dc at:0 y:0 width:width height:height disabled:NO
                        paint:^(CGContextRef c, CGFloat w, CGFloat h) {
                            const CRTheme *theme = _crb_theme();
                            CGContextTranslateCTM(c, inX / scale, inY / scale);
                            switch (peer->nativeKind) {
                                case _CRNativeButton:
                                    if (check) {
                                        paint_mark(peer, c, title.boxTop, radio);
                                        if (shows_focus(peer) && title.text && title.text[0]) {
                                            CGRect around = CGRectInset(points_of(title.place, scale), -1.5, 0.5);
                                            stroke_rounded(c, around, 2, theme->accentBackground, 1);
                                        }
                                        break;
                                    }
                                    paint_face(peer, c, w, h, (SendMessageW(hwnd, BM_GETSTATE, 0, 0) & BST_PUSHED) != 0,
                                               type == BS_DEFPUSHBUTTON);
                                    if (shows_focus(peer)) {
                                        stroke_rounded(c, CGRectMake(2.5, 2.5, w - 5, h - 5), 3, theme->accentBackground, 1);
                                    }
                                    break;
                                case _CRNativeCombo: {
                                    HWND focus = GetFocus();
                                    BOOL open = SendMessageW(hwnd, CB_GETDROPPEDSTATE, 0, 0) != 0;
                                    paint_face(peer, c, w, h, listOnly && open, !listOnly && focus && IsChild(hwnd, focus));
                                    paint_arrow(c, w, h);
                                    if (listOnly && shows_focus(peer)) {
                                        stroke_rounded(c, CGRectMake(2.5, 2.5, w - 5, h - 5), 3, theme->accentBackground, 1);
                                    }
                                    break;
                                }
                                case _CRNativeSlider:
                                    paint_slider(peer, c, w, h, scale);
                                    break;
                                case _CRNativeProgress:
                                    CGContextTranslateCTM(c, -inX / scale, -inY / scale);
                                    paint_progress(peer, c, w, h);
                                    break;
                                case _CRNativeTabs:
                                    paint_tabs(peer, c, scale);
                                    break;
                                default:
                                    break;
                            }
                        }];
    if (peer->nativeKind == _CRNativeButton && check) {
        if (title.text && title.text[0]) draw_text(peer, dc, title.text, title.place, title.flags);
    } else if (peer->nativeKind == _CRNativeButton) {
        WCHAR *text = window_text(hwnd);
        if (text) draw_text(peer, dc, text, (RECT){ 0, 0, width, height }, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        free(text);
    } else if (is_combo(peer) && listOnly) {
        WCHAR *text = selected_text(hwnd);
        RECT r = { (LONG)(kComboTextLeft * scale + 0.5), 0, width - (LONG)(kArrowRoom * scale + 0.5), height };
        if (text) draw_text(peer, dc, text, r, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        free(text);
    } else if (peer->nativeKind == _CRNativeTabs) {
        draw_tab_labels(peer, dc);
    }
    free(title.text);
    BitBlt(target, frame ? 0 : -inX, frame ? 0 : -inY, width, height, dc, 0, 0, SRCCOPY);
    SelectObject(dc, old);
    DeleteObject(bitmap);
    DeleteDC(dc);
}

/* The windows inside the control (the edit of a combo box) paint themselves */
static void exclude_children(HWND hwnd, HDC dc) {
    for (HWND child = GetWindow(hwnd, GW_CHILD); child; child = GetWindow(child, GW_HWNDNEXT)) {
        if (!(GetWindowLongPtrW(child, GWL_STYLE) & WS_VISIBLE)) continue;
        RECT r;
        GetWindowRect(child, &r);
        MapWindowPoints(NULL, hwnd, (POINT *)&r, 2);
        ExcludeClipRect(dc, r.left, r.top, r.right, r.bottom);
    }
}

static void track_pointer(_CRWin32Control *peer, UINT message) {
    int hot = 0;
    if (message == WM_MOUSEMOVE) hot = peer->nativeKind == _CRNativeTabs ? tab_under_pointer(peer->hwnd) + 1 : 1;
    if (hot == peer->darkHot) return;
    if (hot) {
        TRACKMOUSEEVENT track = { sizeof(track), TME_LEAVE, peer->hwnd, 0 };
        TrackMouseEvent(&track);
    }
    peer->darkHot = hot;
    InvalidateRect(peer->hwnd, NULL, FALSE);
}

BOOL _cr_win32_dark_message(_CRWin32Control *peer, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result) {
    (void)lparam;
    if (!paints_dark(peer)) return NO;
    HWND hwnd = peer->hwnd;
    *result = 0;
    switch (message) {
        case WM_ERASEBKGND:
            *result = 1;
            return YES;
        case WM_PAINT: {
            PAINTSTRUCT paint;
            HDC given = (HDC)wparam, dc = given ? given : BeginPaint(hwnd, &paint);
            exclude_children(hwnd, dc);
            paint_control(peer, dc, NO);
            if (!given) EndPaint(hwnd, &paint);
            return YES;
        }
        case WM_PRINTCLIENT:
            paint_control(peer, (HDC)wparam, NO);
            return YES;
        case WM_NCPAINT: {
            HDC dc = GetWindowDC(hwnd);
            RECT window, client;
            GetWindowRect(hwnd, &window);
            GetClientRect(hwnd, &client);
            MapWindowPoints(hwnd, NULL, (POINT *)&client, 2);
            OffsetRect(&client, -window.left, -window.top);
            ExcludeClipRect(dc, client.left, client.top, client.right, client.bottom);
            paint_control(peer, dc, YES);
            ReleaseDC(hwnd, dc);
            return YES;
        }
        case WM_MOUSEMOVE:
        case WM_MOUSELEAVE:
            track_pointer(peer, message);
            return NO;
        default:
            return NO;
    }
}

/* Messages which change what the control shows, some of which it answers by painting at once. The messages above WM_USER
   mean something else in each class. */
static BOOL changes_picture(_CRWin32Control *peer, UINT message) {
    switch (message) {
        case WM_SETFOCUS:
        case WM_KILLFOCUS:
        case WM_ENABLE:
        case WM_SETTEXT:
        case WM_LBUTTONDOWN:
        case WM_LBUTTONUP:
        case WM_LBUTTONDBLCLK:
        case WM_CAPTURECHANGED:
        case WM_KEYDOWN:
        case WM_KEYUP:
        case WM_UPDATEUISTATE:
            return YES;
        default:
            break;
    }
    switch (peer->nativeKind) {
        case _CRNativeButton:
            return message == BM_SETCHECK || message == BM_SETSTATE || message == BM_SETSTYLE;
        case _CRNativeCombo:
            return message == CB_SETCURSEL || message == CB_RESETCONTENT || message == CB_SHOWDROPDOWN ||
                   message == CB_ADDSTRING || message == WM_COMMAND;
        case _CRNativeTabs:
            return message == TCM_SETCURSEL || message == TCM_INSERTITEMW || message == TCM_DELETEITEM ||
                   message == TCM_SETITEMW || message == TCM_SETITEMSIZE;
        case _CRNativeSlider:
            return message == TBM_SETPOS || message == TBM_SETRANGEMIN || message == TBM_SETRANGEMAX ||
                   message == TBM_SETTHUMBLENGTH || message == WM_TIMER ||
                   (message == WM_MOUSEMOVE && GetCapture() == peer->hwnd);
        case _CRNativeProgress:
            return message == PBM_SETPOS || message == PBM_SETRANGE32 || message == PBM_SETMARQUEE || message == WM_TIMER;
        default:
            return NO;
    }
}

void _cr_win32_dark_after(_CRWin32Control *peer, HWND part, UINT message) {
    if (!peer || !peer->hwnd || !paints_dark(peer)) return;
    if (part != peer->hwnd && message != WM_SETFOCUS && message != WM_KILLFOCUS) return;
    if (changes_picture(peer, message)) InvalidateRect(peer->hwnd, NULL, FALSE);
}

/* --- The frame of a text field: the system's is white --- */

void _cr_win32_dark_field_frame(_CRWin32Control *peer, BOOL focused) {
    const CRTheme *theme = _crb_theme();
    RECT window, client;
    GetWindowRect(peer->hwnd, &window);
    GetClientRect(peer->hwnd, &client);
    MapWindowPoints(peer->hwnd, NULL, (POINT *)&client, 2);
    OffsetRect(&client, -window.left, -window.top);
    OffsetRect(&window, -window.left, -window.top);
    CRThemeRGB bg = theme->viewBackground, line = theme->accentBackground, fg = theme->windowForeground;
    double part = peer->enabled ? 0.25 : 0.12;
    if (!focused) line = (CRThemeRGB){ bg.r + (fg.r - bg.r) * part, bg.g + (fg.g - bg.g) * part, bg.b + (fg.b - bg.b) * part };
    HDC dc = GetWindowDC(peer->hwnd);
    ExcludeClipRect(dc, client.left, client.top, client.right, client.bottom);
    HBRUSH brush = (HBRUSH)GetStockObject(DC_BRUSH);
    SetDCBrushColor(dc, RGB((int)(bg.r * 255), (int)(bg.g * 255), (int)(bg.b * 255)));
    FillRect(dc, &window, brush);
    SetDCBrushColor(dc, RGB((int)(line.r * 255), (int)(line.g * 255), (int)(line.b * 255)));
    FrameRect(dc, &window, brush);
    ReleaseDC(peer->hwnd, dc);
}

/* --- A dialog of the system with a hook procedure: its controls are painted as those above --- */

#define CR_DIALOG_SUBCLASS_ID 3
#define CR_DWM_DARK_MODE 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */

static COLORREF colorref(CRThemeRGB c) {
    return RGB((int)(c.r * 255 + 0.5), (int)(c.g * 255 + 0.5), (int)(c.b * 255 + 0.5));
}

static BOOL is_class(HWND hwnd, const WCHAR *name) {
    WCHAR class[16] = { 0 };
    GetClassNameW(hwnd, class, 16);
    return _wcsicmp(class, name) == 0;
}

/* Only the frame and its title: the controls in it are windows beside it, and what is behind it is the dialog's */
static void paint_group(_CRWin32Control *peer) {
    HWND hwnd = peer->hwnd;
    PAINTSTRUCT paint;
    HDC dc = BeginPaint(hwnd, &paint);
    CRThemeRGB bg = _crb_theme()->windowBackground, fg = _crb_theme()->windowForeground;
    RECT frame;
    GetClientRect(hwnd, &frame);
    HGDIOBJ old = SelectObject(dc, peer->font ? (HGDIOBJ)peer->font : GetStockObject(DEFAULT_GUI_FONT));
    WCHAR *text = window_text(hwnd);
    RECT title = { 0, 0, 0, 0 };
    TEXTMETRICW metrics = { 0 };
    GetTextMetricsW(dc, &metrics);
    if (text && text[0]) DrawTextW(dc, text, -1, &title, DT_CALCRECT | DT_SINGLELINE);
    SelectObject(dc, old);
    frame.top += metrics.tmHeight / 2;
    HBRUSH brush = (HBRUSH)GetStockObject(DC_BRUSH);
    SetDCBrushColor(dc, colorref((CRThemeRGB){ bg.r + (fg.r - bg.r) * 0.25, bg.g + (fg.g - bg.g) * 0.25,
                                               bg.b + (fg.b - bg.b) * 0.25 }));
    FrameRect(dc, &frame, brush);
    if (title.right > 0) {
        int gap = (int)(2 * peer->fontScale + 0.5);
        OffsetRect(&title, (int)(9 * peer->fontScale + 0.5), 0);
        RECT behind = { title.left - gap, title.top, title.right + gap, title.bottom };
        SetDCBrushColor(dc, colorref(bg));
        FillRect(dc, &behind, brush);
        draw_text(peer, dc, text, title, DT_LEFT | DT_SINGLELINE);
    }
    free(text);
    EndPaint(hwnd, &paint);
}

static LRESULT dialog_control_message(_CRWin32Control *peer, UINT message, WPARAM wparam, LPARAM lparam) {
    HWND hwnd = peer->hwnd;
    LRESULT result = 0;
    if (message == WM_PAINT || message == WM_NCPAINT || message == WM_PRINTCLIENT) {
        /* the dialog's own, which it may change (on another monitor) */
        peer->font = (HFONT)SendMessageW(hwnd, WM_GETFONT, 0, 0);
        peer->fontScale = GetDpiForWindow(hwnd) / 96.0;
        peer->enabled = IsWindowEnabled(hwnd) != 0;
    }
    if (peer->nativeKind == _CRNativeButton) {
        if (_cr_win32_dark_message(peer, message, wparam, lparam, &result)) return result;
        result = DefSubclassProc(hwnd, message, wparam, lparam);
        _cr_win32_dark_after(peer, hwnd, message);
        return result;
    }
    if (is_class(hwnd, L"Edit")) {
        if (message == WM_NCPAINT) {
            _cr_win32_dark_field_frame(peer, GetFocus() == hwnd);
            return 0;
        }
        result = DefSubclassProc(hwnd, message, wparam, lparam);
        if (message == WM_SETFOCUS || message == WM_KILLFOCUS) _cr_win32_dark_field_frame(peer, message == WM_SETFOCUS);
        return result;
    }
    if (message == WM_ERASEBKGND) return 1;
    if (message == WM_PAINT) {
        paint_group(peer);
        return 0;
    }
    result = DefSubclassProc(hwnd, message, wparam, lparam);
    if (message == WM_ENABLE || message == WM_SETTEXT || message == WM_UPDATEUISTATE) InvalidateRect(hwnd, NULL, FALSE);
    return result;
}

static LRESULT CALLBACK dialog_control_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                            DWORD_PTR data) {
    _CRWin32Control *peer = (__bridge _CRWin32Control *)(void *)data;
    if (message == WM_NCDESTROY) {
        RemoveWindowSubclass(hwnd, dialog_control_proc, id);
        /* neither is the peer's to destroy */
        peer->hwnd = NULL;
        peer->font = NULL;
        (void)(__bridge_transfer _CRWin32Control *)(void *)data; /* (until here take_dialog_control's) */
        return DefSubclassProc(hwnd, message, wparam, lparam);
    }
    if (!peer->dark) return DefSubclassProc(hwnd, message, wparam, lparam);
    return dialog_control_message(peer, message, wparam, lparam);
}

static WINBOOL CALLBACK take_dialog_control(HWND hwnd, LPARAM unused) {
    (void)unused;
    BOOL button = is_class(hwnd, L"Button");
    if (!button && !is_class(hwnd, L"Edit")) return TRUE; /* (a label asks for its colours) */
    BOOL group = button && (GetWindowLongPtrW(hwnd, GWL_STYLE) & BS_TYPEMASK) == BS_GROUPBOX;
    _CRWin32Control *peer = [[_CRWin32Control alloc] init];
    peer->hwnd = hwnd;
    peer->nativeKind = button && !group ? _CRNativeButton : _CRNativeOther;
    SetWindowSubclass(hwnd, dialog_control_proc, CR_DIALOG_SUBCLASS_ID, (DWORD_PTR)CFBridgingRetain(peer));
    return TRUE;
}

static WINBOOL CALLBACK update_dialog_control(HWND hwnd, LPARAM dark) {
    DWORD_PTR data = 0;
    if (GetWindowSubclass(hwnd, dialog_control_proc, CR_DIALOG_SUBCLASS_ID, &data)) {
        ((__bridge _CRWin32Control *)(void *)data)->dark = dark != 0;
    }
    return TRUE;
}

void _cr_win32_dark_dialog_update(HWND dialog) {
    WINBOOL title = _crb_theme()->dark;
    DwmSetWindowAttribute(dialog, CR_DWM_DARK_MODE, &title, sizeof(title));
    EnumChildWindows(dialog, update_dialog_control, _cr_win32_dark_controls());
    if (!IsWindowVisible(dialog)) return;
    /* (as for the title bars of the windows, CRWindow.m) */
    BOOL active = GetActiveWindow() == dialog;
    DefWindowProcW(dialog, WM_NCACTIVATE, !active, 0);
    DefWindowProcW(dialog, WM_NCACTIVATE, active, 0);
    RedrawWindow(dialog, NULL, NULL, RDW_FRAME | RDW_ERASE | RDW_INVALIDATE | RDW_ALLCHILDREN);
}

void _cr_win32_dark_dialog_begin(HWND dialog) {
    EnumChildWindows(dialog, take_dialog_control, 0);
    _cr_win32_dark_dialog_update(dialog);
}

HBRUSH _cr_win32_dark_dialog_colours(UINT message, HDC dc) {
    if (!_cr_win32_dark_controls()) return NULL;
    BOOL field = message == WM_CTLCOLOREDIT;
    if (!field && message != WM_CTLCOLORDLG && message != WM_CTLCOLORSTATIC && message != WM_CTLCOLORBTN) return NULL;
    const CRTheme *theme = _crb_theme();
    COLORREF background = colorref(field ? theme->viewBackground : theme->windowBackground);
    SetTextColor(dc, colorref(field ? theme->viewForeground : theme->windowForeground));
    SetBkColor(dc, background);
    SetDCBrushColor(dc, background);
    return (HBRUSH)GetStockObject(DC_BRUSH);
}

#endif /* _WIN32 */
