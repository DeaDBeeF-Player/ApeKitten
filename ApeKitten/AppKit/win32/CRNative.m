/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The native controls in the windowless view tree (_cr_win32_control.h): their child windows, where they are, how much
 * of them shows, their font, the messages they send to their parent and the keys they get.
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../backend/_crb_theme.h"
#import "../backend/_crb_drawing.h"
#import "../backend/_crb_image.h"
#include <richedit.h>

#define CR_PEER_PROPERTY L"ApeKittenPeer"
#define CR_SUBCLASS_ID 1

static HWND g_parking; /* the parent of the controls which are in no window */

static _CRWin32Control *_cr_peer_of(HWND hwnd) {
    return hwnd ? (__bridge _CRWin32Control *)(void *)GetPropW(hwnd, CR_PEER_PROPERTY) : nil;
}

BOOL _cr_win32_native_is_peer(HWND hwnd) {
    return _cr_peer_of(hwnd) != nil;
}

static LRESULT CALLBACK _cr_parking_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    LRESULT result = 0;
    if (_cr_win32_control_message(nil, message, wparam, lparam, &result)) return result;
    return DefWindowProcW(hwnd, message, wparam, lparam);
}

static HWND _cr_parking(void) {
    if (!g_parking) {
        WNDCLASSW cls = { 0 };
        cls.lpfnWndProc = _cr_parking_proc;
        cls.hInstance = GetModuleHandleW(NULL);
        cls.lpszClassName = L"ApeKittenParking";
        RegisterClassW(&cls);
        /* never shown; not a message only window, whose children could not be moved to a real one everywhere */
        g_parking = CreateWindowExW(WS_EX_TOOLWINDOW, cls.lpszClassName, L"", WS_POPUP, 0, 0, 0, 0, NULL, NULL,
                                    cls.hInstance, NULL);
    }
    return g_parking;
}

double _cr_win32_peer_scale(_CRWin32View *peer) {
    _CRWin32Window *w = _cr_win32_view_window(peer);
    if (w && w->hwnd) return _cr_win32_window_scale(w);
    UINT dpi = GetDpiForSystem();
    return dpi ? dpi / 96.0 : 1.0;
}

/* --- Keys --- */

/* The keys of a native control go to the window first (key equivalents, the Escape and Return buttons, Tab) */
static BOOL _cr_native_key(_CRWin32Control *peer, WPARAM wparam, LPARAM lparam) {
    if ([peer keyBeforeWindow:wparam]) return YES;
    if ([peer keyGoesToControl]) return NO;
    _CRWin32Window *w = _cr_win32_view_window(peer);
    if (w && _cr_win32_control_key(w, wparam, lparam, peer->editsText)) return YES;
    return [peer nativeKey:wparam];
}

/* --- Secondary clicks --- */

/* A native control has no use for a secondary click: it is the window's, which gives it to the view (its context menu). Only
   a text whose view has no answer of its own keeps it, for its menu (cut, copy, paste), unless the window takes it. */
static BOOL _cr_native_secondary_press(_CRWin32Control *peer, HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    peer->pressTaken = NO;
    _CRWin32Window *w = _cr_win32_view_window(peer);
    if (!w || !w->hwnd) return NO;
    POINT p = { (short)LOWORD(lparam), (short)HIWORD(lparam) };
    MapWindowPoints(hwnd, w->hwnd, &p, 1);
    if (peer->editsText && !_CRViewAnswersSecondaryClick(_cr_win32_view_nsview(peer))) {
        /* (the text opens its menu when the button is released: it isn't to get that either) */
        peer->pressTaken = _cr_win32_input_window_takes_press(w, CRButtonSecondary, p.x, p.y);
        return peer->pressTaken;
    }
    SendMessageW(w->hwnd, message, wparam, MAKELPARAM(p.x, p.y));
    return YES;
}

static LRESULT CALLBACK _cr_native_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                        DWORD_PTR data);
static LRESULT _cr_native_proc_impl(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam);

/* A message which comes from a loop of the system (a menu, the sizing of a window) is not inside the pool of the
   application's loop: what its handling autoreleases is released when it is handled */
static LRESULT CALLBACK _cr_native_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                        DWORD_PTR data) {
    (void)id;
    (void)data;
    @autoreleasepool {
        LRESULT result = _cr_native_proc_impl(hwnd, message, wparam, lparam);
        _cr_win32_dark_after(_cr_peer_of(hwnd), hwnd, message);
        return result;
    }
}

static HBRUSH _cr_field_colours(HDC dc);
static void _cr_own_text_colour(HDC dc, HWND hwnd);

static LRESULT _cr_native_proc_impl(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    _CRWin32Control *peer = _cr_peer_of(hwnd); /* (a strong reference while the message is handled) */
    if (message == WM_NCDESTROY) {
        RemovePropW(hwnd, CR_PEER_PROPERTY);
        RemoveWindowSubclass(hwnd, _cr_native_proc, CR_SUBCLASS_ID);
    }
    if (!peer) return DefSubclassProc(hwnd, message, wparam, lparam);
    LRESULT result = 0;
    if (_cr_win32_popup_message(hwnd, message, wparam, lparam, &result)) return result;
    if (message == WM_KEYUP || message == WM_SYSKEYUP) {
        _CRWin32Window *w = _cr_win32_view_window(peer);
        if (w) _cr_win32_control_key_up(w, wparam, lparam);
    }
    if (message == WM_MOUSEMOVE || message == WM_MOUSELEAVE) {
        _CRWin32Window *w = _cr_win32_view_window(peer);
        if (w && w->hwnd && w->nsWindow) {
            if (message == WM_MOUSEMOVE) _cr_win32_input_native_motion(w, hwnd, wparam, lparam);
            else _cr_win32_input_native_leave(w);
            if (_cr_peer_of(hwnd) != peer) return 0; /* what a view did took the control away */
        }
    }
    /* A button which is painted here covers all of its window. The system would clear it first, and not only right before:
       a call which gives any window another place clears all those which wait for their paint, and the button would be gone
       until then. */
    if (message == WM_ERASEBKGND && hwnd == peer->hwnd && peer->ownerDrawn && peer->nativeKind == _CRNativeButton) return 1;
    if (hwnd == peer->hwnd && [peer ownMessage:message wparam:wparam lparam:lparam result:&result]) return result;
    if ([peer nativeMessage:message wparam:wparam lparam:lparam result:&result]) return result;
    if (hwnd == peer->hwnd && _cr_win32_dark_message(peer, message, wparam, lparam, &result)) return result;
    /* a combo box answers for its edit and its list, not always by asking its own parent */
    if (peer->dark && peer->nativeKind == _CRNativeCombo &&
        (message == WM_CTLCOLOREDIT || message == WM_CTLCOLORSTATIC || message == WM_CTLCOLORLISTBOX)) {
        result = (LRESULT)_cr_field_colours((HDC)wparam);
        if (message != WM_CTLCOLORLISTBOX) _cr_own_text_colour((HDC)wparam, (HWND)lparam);
        return result;
    }
    switch (message) {
        case WM_SETFOCUS: {
            result = DefSubclassProc(hwnd, message, wparam, lparam);
            if (_cr_win32_focus_is_borrowed((HWND)wparam)) return result;
            _CRWin32Window *w = _cr_win32_view_window(peer);
            if (w && w->focus != peer) _cr_win32_window_set_focus(w, peer);
            [peer focusChanged:YES];
            return result;
        }
        case WM_KILLFOCUS:
            result = DefSubclassProc(hwnd, message, wparam, lparam);
            if (!_cr_win32_focus_is_borrowed((HWND)wparam)) [peer focusChanged:NO];
            return result;
        case WM_KEYDOWN:
        case WM_SYSKEYDOWN:
            if (_cr_native_key(peer, wparam, lparam)) return 0;
            break;
        case WM_RBUTTONDOWN:
        case WM_RBUTTONDBLCLK:
            if (_cr_native_secondary_press(peer, hwnd, message, wparam, lparam)) return 0;
            break;
        case WM_RBUTTONUP:
            if (!peer->pressTaken) break;
            peer->pressTaken = NO;
            return 0;
        case WM_GETDLGCODE:
            return DefSubclassProc(hwnd, message, wparam, lparam) | DLGC_WANTTAB;
        case WM_PRINTCLIENT:
            result = DefSubclassProc(hwnd, message, wparam, lparam);
            [peer nativePart:hwnd paintedInto:(HDC)wparam];
            _cr_win32_popup_field_painted(peer, hwnd, (HDC)wparam);
            return result;
        case WM_PAINT: {
            if (!peer->editsText) break;
            /* only where the control has painted: text drawn over itself would get darker edges */
            HRGN region = CreateRectRgn(0, 0, 0, 0);
            GetUpdateRgn(hwnd, region, FALSE);
            result = DefSubclassProc(hwnd, message, wparam, lparam);
            BOOL caret = HideCaret(hwnd);
            HDC dc = GetDC(hwnd);
            SelectClipRgn(dc, region);
            [peer nativePart:hwnd paintedInto:dc];
            _cr_win32_popup_field_painted(peer, hwnd, dc);
            ReleaseDC(hwnd, dc);
            if (caret) ShowCaret(hwnd);
            DeleteObject(region);
            return result;
        }
        default:
            break;
    }
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

/* --- Life --- */

static _CRNativeKind _cr_native_kind(const WCHAR *windowClass) {
    static const struct {
        const WCHAR *windowClass;
        _CRNativeKind kind;
    } kinds[] = { { L"BUTTON", _CRNativeButton },
                  { L"COMBOBOX", _CRNativeCombo },
                  { WC_TABCONTROLW, _CRNativeTabs },
                  { TRACKBAR_CLASSW, _CRNativeSlider },
                  { PROGRESS_CLASSW, _CRNativeProgress },
                  { L"SCROLLBAR", _CRNativeScroller },
                  { MSFTEDIT_CLASS, _CRNativeScroller } };
    for (size_t i = 0; i < sizeof(kinds) / sizeof(kinds[0]); i++) {
        if (_wcsicmp(windowClass, kinds[i].windowClass) == 0) return kinds[i].kind;
    }
    return _CRNativeOther;
}

void _cr_win32_native_create(_CRWin32Control *peer, const WCHAR *windowClass, DWORD style, DWORD exStyle) {
    CR_ACTCTX_SCOPE;
    peer->nativeKind = _cr_native_kind(windowClass);
    peer->hwnd = CreateWindowExW(exStyle, windowClass, L"", style | WS_CHILD | WS_CLIPSIBLINGS, 0, 0, 10, 10,
                                 _cr_parking(), NULL, GetModuleHandleW(NULL), NULL);
    if (!peer->hwnd) return;
    SetPropW(peer->hwnd, CR_PEER_PROPERTY, (__bridge void *)peer);
    SetWindowSubclass(peer->hwnd, _cr_native_proc, CR_SUBCLASS_ID, 0);
    peer->fontScale = 0;
    _cr_win32_native_apply_font(peer, _cr_win32_peer_scale(peer));
}

void _cr_win32_native_attach(_CRWin32Control *peer, HWND part) {
    SetPropW(part, CR_PEER_PROPERTY, (__bridge void *)peer);
    SetWindowSubclass(part, _cr_native_proc, CR_SUBCLASS_ID, 0);
}

void _cr_win32_native_detach(HWND part) {
    RemovePropW(part, CR_PEER_PROPERTY);
}

/* --- Fonts and text --- */

static NSString *_cr_installed_family(NSString *family) {
    if (!family.length) return _crb_system_font_family();
    if ([family isEqualToString:@"Monospace"] || [family isEqualToString:@"Menlo"]) return @"Consolas";
    return family;
}

NSString *_cr_win32_font_family(_CRWin32Control *peer) {
    return _cr_installed_family(peer->fontFamily);
}

HFONT _cr_win32_font_create(NSString *family, double size, BOOL bold, BOOL italic, double scale) {
    LOGFONTW spec = { 0 };
    spec.lfHeight = -(LONG)(size * scale + 0.5); /* a point of AppKit is a pixel at 96 dpi */
    spec.lfWeight = bold ? FW_BOLD : FW_NORMAL;
    spec.lfItalic = italic ? TRUE : FALSE;
    spec.lfCharSet = DEFAULT_CHARSET;
    spec.lfQuality = DEFAULT_QUALITY; /* as the system smooths text (not always ClearType), also when that changes */
    WCHAR *face = _cr_win32_wstring(_cr_installed_family(family));
    if (face) wcsncpy(spec.lfFaceName, face, LF_FACESIZE - 1);
    free(face);
    return CreateFontIndirectW(&spec);
}

void _cr_win32_native_apply_font(_CRWin32Control *peer, double scale) {
    if (!peer->hwnd || (peer->font && peer->fontScale == scale)) return;
    HFONT font = _cr_win32_font_create(peer->fontFamily, peer->fontSize, peer->fontBold, NO, scale);
    if (!font) return;
    SendMessageW(peer->hwnd, WM_SETFONT, (WPARAM)font, TRUE);
    if (peer->font) DeleteObject(peer->font);
    peer->font = font;
    peer->fontScale = scale;
    [peer fontChanged];
}

NSSize _cr_win32_native_text_size(_CRWin32Control *peer, NSString *text) {
    double scale = _cr_win32_peer_scale(peer);
    _cr_win32_native_apply_font(peer, scale);
    WCHAR *string = _cr_win32_wstring(text ?: @"");
    HDC dc = GetDC(NULL);
    HGDIOBJ old = SelectObject(dc, peer->font ? (HGDIOBJ)peer->font : GetStockObject(DEFAULT_GUI_FONT));
    SIZE size = { 0, 0 };
    if (string) GetTextExtentPoint32W(dc, string, (int)wcslen(string), &size);
    SelectObject(dc, old);
    ReleaseDC(NULL, dc);
    free(string);
    return NSMakeSize(ceil(size.cx / scale), ceil(size.cy / scale));
}

void _cr_win32_font_metrics(_CRWin32Control *peer, double *lineHeight, double *ascent) {
    _cr_gp_font_metrics([_cr_win32_font_family(peer) UTF8String], peer->fontSize, peer->fontBold, lineHeight, ascent);
}

NSString *_cr_win32_window_text(HWND hwnd) {
    int length = GetWindowTextLengthW(hwnd);
    WCHAR *wide = calloc((size_t)length + 1, sizeof(WCHAR));
    if (!wide) return @"";
    GetWindowTextW(hwnd, wide, length + 1);
    int bytes = WideCharToMultiByte(CP_UTF8, 0, wide, -1, NULL, 0, NULL, NULL);
    char *utf8 = bytes > 0 ? malloc((size_t)bytes) : NULL;
    NSString *text = nil;
    if (utf8 && WideCharToMultiByte(CP_UTF8, 0, wide, -1, utf8, bytes, NULL, NULL)) {
        text = [NSString stringWithUTF8String:utf8];
    }
    free(utf8);
    free(wide);
    return text ?: @"";
}

void _cr_win32_focused_by_program(_CRWin32View *v) {
    if ([v isKindOfClass:[_CRWin32Control class]]) [(_CRWin32Control *)v focusedByProgram];
}

/* --- Painting --- */

void _cr_win32_native_redraw(_CRWin32Control *peer) {
    if (peer->hwnd) InvalidateRect(peer->hwnd, NULL, TRUE);
    _CRWin32Window *w = _cr_win32_view_window(peer);
    if (w && w->layered) _cr_win32_window_invalidate(w); /* (its picture is a part of the window's) */
}

void _cr_win32_control_changed(_CRWin32View *peer) {
    _cr_win32_schedule_layout(peer);
    _CRWin32Window *w = _cr_win32_view_window(peer);
    if (w && w->hwnd) _cr_win32_view_repaint(peer);
}

/* The pixels of the window's back buffer under the native control of a peer, as a brush and as a hash of them */
static void _cr_refresh_background(_CRWin32Window *w, _CRWin32Control *peer) {
    RECT r;
    GetWindowRect(peer->hwnd, &r);
    MapWindowPoints(NULL, w->hwnd, (POINT *)&r, 2);
    int width = r.right - r.left, height = r.bottom - r.top;
    /* (a combo box's window includes its list) */
    int closed = (int)(peer->height * peer->fontScale + 0.5);
    if (height > closed * 2 && closed > 0) height = closed;
    if (width <= 0 || height <= 0 || width > 8192 || height > 8192) return;
    size_t stride;
    unsigned char *pixels = _cr_image_pixels(w->back, &stride);
    int backWidth = (int)CGImageGetWidth(w->back), backHeight = (int)CGImageGetHeight(w->back);
    uint64_t hash = 1469598103934665603ull ^ (uint64_t)((uint32_t)width << 16 ^ (uint32_t)height);
    for (int y = r.top < 0 ? 0 : r.top; y < r.top + height && y < backHeight; y++) {
        const uint32_t *row = (const uint32_t *)(const void *)(pixels + (size_t)y * stride);
        for (int x = r.left < 0 ? 0 : r.left; x < r.left + width && x < backWidth; x++) {
            hash = (hash ^ (row[x] & 0xFFFFFF)) * 1099511628211ull; /* (the alpha of the back buffer means nothing) */
        }
    }
    if (peer->background && hash == peer->backgroundHash) return;
    HDC screen = GetDC(NULL);
    HDC source = CreateCompatibleDC(screen), copy = CreateCompatibleDC(screen);
    HBITMAP bitmap = CreateCompatibleBitmap(screen, width, height);
    HGDIOBJ oldSource = SelectObject(source, (HBITMAP)_cr_image_hbitmap(w->back));
    HGDIOBJ oldCopy = SelectObject(copy, bitmap);
    /* The window's colour where the back buffer doesn't reach, as in a window which grows: the system copies black there. */
    RECT back = { 0, 0, backWidth, backHeight }, wanted = { r.left, r.top, r.left + width, r.top + height }, all, there;
    SetRect(&all, 0, 0, width, height);
    if (!IntersectRect(&there, &back, &wanted)) SetRectEmpty(&there);
    if (!EqualRect(&there, &wanted)) {
        CRThemeRGB c = _crb_theme()->windowBackground;
        HBRUSH brush = CreateSolidBrush(RGB((int)(c.r * 255 + 0.5), (int)(c.g * 255 + 0.5), (int)(c.b * 255 + 0.5)));
        FillRect(copy, &all, brush);
        DeleteObject(brush);
    }
    BitBlt(copy, there.left - r.left, there.top - r.top, there.right - there.left, there.bottom - there.top, source,
           there.left, there.top, SRCCOPY);
    SelectObject(source, oldSource);
    SelectObject(copy, oldCopy);
    if (peer->background) DeleteObject(peer->background);
    peer->background = CreatePatternBrush(bitmap);
    peer->backgroundHash = hash;
    DeleteObject(bitmap);
    DeleteDC(source);
    DeleteDC(copy);
    ReleaseDC(NULL, screen);
    /* a trackbar asks for its background once, and again after this (a dark one is painted here) */
    if (peer->nativeKind == _CRNativeSlider && !peer->dark) SendMessageW(peer->hwnd, WM_THEMECHANGED, 0, 0);
    /* (with its frame: that of a search field shows what is behind it at the corners) */
    RedrawWindow(peer->hwnd, NULL, NULL, RDW_FRAME | RDW_ERASE | RDW_INVALIDATE);
}

static void _cr_refresh_backgrounds(_CRWin32Window *w, _CRWin32View *v) {
    if (v->hwnd && [v isKindOfClass:[_CRWin32Control class]]) {
        _CRWin32Control *peer = (_CRWin32Control *)v;
        RECT r;
        GetWindowRect(peer->hwnd, &r);
        MapWindowPoints(NULL, w->hwnd, (POINT *)&r, 2);
        if (!peer->background || !EqualRect(&r, &peer->backgroundRect) ||
            _cr_win32_places_touch(&w->behindControls, &r)) {
            peer->backgroundStale = YES;
        }
        if (peer->backgroundStale && IsWindowVisible(peer->hwnd)) {
            peer->backgroundStale = NO;
            peer->backgroundRect = r;
            _cr_refresh_background(w, peer);
        }
    }
    for (_CRWin32View *child in v->children) _cr_refresh_backgrounds(w, child);
}

void _cr_win32_native_refresh(_CRWin32Window *w) {
    if (!w->back) return;
    _cr_refresh_backgrounds(w, w->root);
    w->behindControls.count = 0;
}

/* The place of a child window which shows, in pixels of the window; what of it is cut off is not in the region (which is made
   here) */
static HRGN _cr_shown_region(HWND parent, HWND child, RECT *place) {
    GetWindowRect(child, place);
    MapWindowPoints(NULL, parent, (POINT *)place, 2);
    HRGN region = CreateRectRgnIndirect(place), cut = CreateRectRgn(0, 0, 0, 0);
    if (GetWindowRgn(child, cut) != ERROR) {
        OffsetRgn(cut, place->left, place->top);
        CombineRgn(region, region, cut, RGN_AND);
    }
    DeleteObject(cut);
    return region;
}

void _cr_win32_native_print(_CRWin32Window *w, HDC picture, HRGN region) {
    HWND arrived[64];
    int count = 0;
    for (_CRWin32View *v in w->arrived) {
        if (count == 64) break; /* (the others appear when they are painted) */
        if (v->hwnd && GetParent(v->hwnd) == w->hwnd && IsWindowVisible(v->hwnd)) arrived[count++] = v->hwnd;
    }
    for (HWND child = GetWindow(w->hwnd, GW_CHILD); child; child = GetWindow(child, GW_HWNDNEXT)) {
        BOOL arrives = NO;
        for (int i = 0; i < count; i++) arrives = arrives || arrived[i] == child;
        if (arrives || !IsWindowVisible(child)) continue;
        RECT place;
        HRGN shown = _cr_shown_region(w->hwnd, child, &place);
        CombineRgn(region, region, shown, RGN_DIFF);
        DeleteObject(shown);
    }
    /* (each one into a bitmap of its own: a control takes the origin of the DC for its own when it is painted) */
    HDC memory = CreateCompatibleDC(picture);
    for (int i = 0; i < count; i++) {
        RECT place;
        HRGN shown = _cr_shown_region(w->hwnd, arrived[i], &place);
        int width = place.right - place.left, height = place.bottom - place.top;
        HBITMAP bitmap = width > 0 && height > 0 && width <= 8192 && height <= 8192
                             ? CreateCompatibleBitmap(picture, width, height) : NULL;
        if (bitmap) {
            HGDIOBJ old = SelectObject(memory, bitmap);
            int saved = SaveDC(memory);
            BitBlt(memory, 0, 0, width, height, picture, place.left, place.top, SRCCOPY);
            SendMessageW(arrived[i], WM_PRINT, (WPARAM)memory,
                         PRF_CLIENT | PRF_NONCLIENT | PRF_ERASEBKGND | PRF_CHILDREN);
            RestoreDC(memory, saved);
            SelectClipRgn(picture, shown);
            BitBlt(picture, place.left, place.top, width, height, memory, 0, 0, SRCCOPY);
            SelectClipRgn(picture, NULL);
            SelectObject(memory, old);
            DeleteObject(bitmap);
        }
        DeleteObject(shown);
    }
    DeleteDC(memory);
}

void _cr_win32_native_theme_changed(_CRWin32View *v) {
    if (v->hwnd && [v isKindOfClass:[_CRWin32Control class]]) {
        _CRWin32Control *peer = (_CRWin32Control *)v;
        BOOL was = peer->dark;
        _cr_win32_native_update_look(peer);
        if (peer->dark == was) [peer themeChanged];
        _cr_win32_native_redraw(peer); /* (the accent may have changed, and nothing behind it) */
    }
    for (_CRWin32View *child in v->children) _cr_win32_native_theme_changed(child);
}

/* --- A picture of the native controls ---
   A native control paints itself over what is behind it. For a picture without that, it is painted twice, over black and
   over white: a pixel which comes out the same is the control's own, one which does not lets the background through by the
   difference. */

/* While a control is painted for a picture: it, and the plain colour which is behind it then */
static __unsafe_unretained _CRWin32Control *g_pictured;
static HBRUSH g_picture_brush;
static COLORREF g_picture_colour;

/* The control over a plain colour (0 or 0xffffff), as an image; the caller releases it */
static CGImageRef _cr_native_over(_CRWin32Control *peer, int width, int height, COLORREF colour) {
    CGImageRef image = _cr_image_create((size_t)width, (size_t)height);
    HBITMAP bitmap = image ? (HBITMAP)_cr_image_hbitmap(image) : NULL;
    if (!bitmap) {
        CGImageRelease(image);
        return NULL;
    }
    HDC dc = CreateCompatibleDC(NULL);
    HGDIOBJ old = SelectObject(dc, bitmap);
    RECT all = { 0, 0, width, height };
    g_pictured = peer;
    g_picture_colour = colour;
    g_picture_brush = CreateSolidBrush(colour);
    FillRect(dc, &all, g_picture_brush);
    SendMessageW(peer->hwnd, WM_PRINT, (WPARAM)dc, PRF_CLIENT | PRF_NONCLIENT | PRF_ERASEBKGND | PRF_CHILDREN);
    g_pictured = nil;
    DeleteObject(g_picture_brush);
    g_picture_brush = NULL;
    SelectObject(dc, old);
    DeleteDC(dc);
    return image;
}

static void _cr_native_paint_picture(_CRWin32Control *peer, CGContextRef context) {
    double scale = _cr_win32_peer_scale(peer);
    RECT frame = { 0, 0, (LONG)(peer->width * scale + 0.5), (LONG)(peer->height * scale + 0.5) }, window;
    RECT place = [peer nativeRectForFrame:frame scale:scale];
    GetWindowRect(peer->hwnd, &window);
    int width = window.right - window.left, height = window.bottom - window.top;
    /* (a combo box's window includes its list) */
    int closed = frame.bottom;
    if (height > closed * 2 && closed > 0) height = closed;
    if (width <= 0 || height <= 0 || width > 8192 || height > 8192) return;
    CGImageRef black = _cr_native_over(peer, width, height, RGB(0, 0, 0));
    CGImageRef white = _cr_native_over(peer, width, height, RGB(255, 255, 255));
    if (black && white) {
        size_t blackStride, whiteStride;
        unsigned char *b = _cr_image_pixels(black, &blackStride), *w = _cr_image_pixels(white, &whiteStride);
        for (int y = 0; y < height; y++) {
            unsigned char *over = b + (size_t)y * blackStride;
            const unsigned char *other = w + (size_t)y * whiteStride;
            for (int x = 0; x < width; x++, over += 4, other += 4) {
                /* (what is over black is the colour times its alpha already; the fringes of ClearType have an alpha for
                   each colour, of which the picture can keep only one) */
                int through = ((other[0] - over[0]) + (other[1] - over[1]) + (other[2] - over[2])) / 3;
                int alpha = 255 - (through < 0 ? 0 : through > 255 ? 255 : through);
                for (int i = 0; i < 3; i++) over[i] = over[i] > alpha ? (unsigned char)alpha : over[i];
                over[3] = (unsigned char)alpha;
            }
        }
        _crb_draw_image(context, CGRectMake(place.left / scale, place.top / scale, width / scale, height / scale), black, 1.0);
    }
    CGImageRelease(black);
    CGImageRelease(white);
}

void _cr_win32_native_paint_picture(_CRWin32View *v, CGContextRef context) {
    if (!v->visible || v->paneHidden || v->opacity <= 0 || v->width <= 0 || v->height <= 0) return;
    if (v->hwnd && !g_pictured && [v isKindOfClass:[_CRWin32Control class]] && !((_CRWin32Control *)v)->inert) {
        _cr_native_paint_picture((_CRWin32Control *)v, context);
    }
    for (_CRWin32View *child in [v->children copy]) {
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, child->x, child->y);
        _cr_win32_native_paint_picture(child, context);
        CGContextRestoreGState(context);
    }
}

/* --- Messages a native control sends to its parent --- */

static void _cr_text_colours(HDC dc) {
    CRThemeRGB fg = _crb_theme()->windowForeground;
    SetTextColor(dc, RGB((int)(fg.r * 255), (int)(fg.g * 255), (int)(fg.b * 255)));
    SetBkMode(dc, TRANSPARENT);
}

static HBRUSH _cr_field_colours(HDC dc) {
    const CRTheme *theme = _crb_theme();
    COLORREF bg = RGB((int)(theme->viewBackground.r * 255), (int)(theme->viewBackground.g * 255),
                      (int)(theme->viewBackground.b * 255));
    SetTextColor(dc, RGB((int)(theme->viewForeground.r * 255), (int)(theme->viewForeground.g * 255),
                         (int)(theme->viewForeground.b * 255)));
    SetBkColor(dc, bg);
    SetDCBrushColor(dc, bg);
    return (HBRUSH)GetStockObject(DC_BRUSH);
}

/* A text field's own colour in its EDIT (the other controls have none) */
static void _cr_own_text_colour(HDC dc, HWND hwnd) {
    _CRWin32Control *peer = _cr_peer_of(hwnd);
    CGFloat rgba[4];
    if (peer && _cr_win32_edit_text_color(peer, rgba)) {
        SetTextColor(dc, RGB((int)(rgba[0] * 255), (int)(rgba[1] * 255), (int)(rgba[2] * 255)));
    }
}

/* What is behind a control in its window, NULL if that is not known */
static HBRUSH _cr_brush_behind(_CRWin32Control *peer) {
    return peer == g_pictured ? g_picture_brush : peer->background;
}

/* An entry without a bezel in a popup shows what the views behind it have drawn: the box of a search field, its colours and
   the text of the empty field */
static HBRUSH _cr_popup_field_brush(_CRWin32Window *w, HDC dc, HWND hwnd) {
    _CRWin32Control *peer = w && w->popup ? _cr_peer_of(hwnd) : nil; /* (nil: the control is in no window yet) */
    if (!peer || GetWindowLongPtrW(peer->hwnd, GWL_EXSTYLE) & WS_EX_CLIENTEDGE) return NULL;
    HBRUSH behind = _cr_brush_behind(peer);
    if (!behind) return NULL;
    _cr_text_colours(dc);
    SetBrushOrgEx(dc, 0, 0, NULL);
    return behind;
}

BOOL _cr_win32_control_message(_CRWin32Window *w, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result) {
    *result = 0;
    switch (message) {
        case WM_COMMAND:
        case WM_HSCROLL:
        case WM_VSCROLL: {
            _CRWin32Control *peer = _cr_peer_of((HWND)lparam);
            if (!peer) return NO;
            if (message == WM_COMMAND) [peer command:HIWORD(wparam)];
            else [peer scrolled:LOWORD(wparam)];
            return YES;
        }
        case WM_NOTIFY: {
            const NMHDR *header = (const NMHDR *)lparam;
            _CRWin32Control *peer = _cr_peer_of(header->hwndFrom);
            if (!peer) return NO;
            [peer notified:header];
            return YES;
        }
        case WM_DRAWITEM: {
            const DRAWITEMSTRUCT *item = (const DRAWITEMSTRUCT *)lparam;
            _CRWin32Control *peer = _cr_peer_of(item->hwndItem);
            if (!peer) return NO;
            [peer drawOwned:item];
            *result = TRUE;
            return YES;
        }
        case WM_CTLCOLOREDIT:
        case WM_CTLCOLORLISTBOX:
            if (message == WM_CTLCOLOREDIT) *result = (LRESULT)_cr_popup_field_brush(w, (HDC)wparam, (HWND)lparam);
            if (!*result) *result = (LRESULT)_cr_field_colours((HDC)wparam);
            if (message == WM_CTLCOLOREDIT) _cr_own_text_colour((HDC)wparam, (HWND)lparam);
            return YES;
        case WM_CTLCOLORSTATIC:
        case WM_CTLCOLORBTN: {
            _CRWin32Control *peer = _cr_peer_of((HWND)lparam);
            if (!peer) return NO;
            /* an entry with a bezel which is read only or disabled keeps the look of an entry */
            if (GetWindowLongPtrW(peer->hwnd, GWL_EXSTYLE) & WS_EX_CLIENTEDGE) {
                *result = (LRESULT)_cr_field_colours((HDC)wparam);
                _cr_own_text_colour((HDC)wparam, (HWND)lparam);
                return YES;
            }
            HBRUSH behind = _cr_brush_behind(peer);
            if (!behind) return NO;
            _cr_text_colours((HDC)wparam);
            _cr_own_text_colour((HDC)wparam, (HWND)lparam);
            SetBrushOrgEx((HDC)wparam, 0, 0, NULL);
            *result = (LRESULT)behind;
            return YES;
        }
        case WM_ERASEBKGND:
        case WM_PRINTCLIENT: {
            /* a control which is painted for a picture asks its parent for what is behind it */
            if (!g_pictured) return NO;
            RECT clip;
            if (GetClipBox((HDC)wparam, &clip) != ERROR) FillRect((HDC)wparam, &clip, g_picture_brush);
            *result = message == WM_ERASEBKGND;
            return YES;
        }
        default:
            return NO;
    }
}

/* --- The peer --- */

@implementation _CRWin32Control

- (instancetype)init {
    self = [super init];
    if (self) {
        enabled = YES;
        fontSize = 13.0;
    }
    return self;
}

- (void)dealloc {
    if (hwnd) {
        RemovePropW(hwnd, CR_PEER_PROPERTY); /* nothing is reported from now on */
        DestroyWindow(hwnd);
        hwnd = NULL;
    }
    if (font) DeleteObject(font);
    if (background) DeleteObject(background);
}

- (void)command:(unsigned)code { (void)code; }
- (void)scrolled:(unsigned)code { (void)code; }
- (void)notified:(const NMHDR *)header { (void)header; }
- (void)drawOwned:(const DRAWITEMSTRUCT *)item {
    int pw = item->rcItem.right - item->rcItem.left, ph = item->rcItem.bottom - item->rcItem.top;
    UINT state = item->itemState;
    [self paintWindowRectInto:item->hDC at:item->rcItem.left y:item->rcItem.top width:pw height:ph
                     disabled:(state & ODS_DISABLED) != 0
                        paint:^(CGContextRef c, CGFloat w, CGFloat h) {
                            [self paintFace:c width:w height:h state:state];
                        }];
}

/* The whole window of the native control, painted with CoreGraphics over what is behind it (the window's back buffer)
   and put into `dc` at x, y; `paint` draws in points */
- (void)paintWindowRectInto:(HDC)dc at:(int)destX y:(int)destY width:(int)pw height:(int)ph disabled:(BOOL)disabled
                      paint:(void (^)(CGContextRef c, CGFloat w, CGFloat h))paint {
    if (pw <= 0 || ph <= 0) return;
    CGContextRef made = CGBitmapContextCreateARGB32((size_t)pw, (size_t)ph);
    CGImageRef image = made ? CGBitmapContextCreateImage(made) : NULL;
    CGContextRelease(made);
    CGContextRef c = image ? _crb_image_context(image) : NULL;
    if (c) {
        BOOL pictured = self == g_pictured; /* (over a plain colour) */
        CRThemeRGB bg = _crb_theme()->windowBackground;
        if (pictured) bg.r = bg.g = bg.b = g_picture_colour ? 1.0 : 0.0;
        CGContextSetRGBFillColor(c, bg.r, bg.g, bg.b, 1.0);
        CGContextFillRect(c, CGRectMake(0, 0, pw, ph));
        /* what is behind the button */
        _CRWin32Window *w = _cr_win32_view_window(self);
        if (!pictured && w && w->back) {
            RECT r;
            GetWindowRect(hwnd, &r);
            MapWindowPoints(NULL, w->hwnd, (POINT *)&r, 2);
            _crb_draw_image(c, CGRectMake(-r.left, -r.top, CGImageGetWidth(w->back), CGImageGetHeight(w->back)),
                            w->back, 1.0);
        }
        double scale = fontScale > 0 ? fontScale : 1.0;
        CGContextScaleCTM(c, scale, scale);
        if (!enabled || disabled) CGContextSetAlpha(c, 0.45);
        paint(c, pw / scale, ph / scale);
        CGContextRelease(c);
        size_t stride;
        _cr_image_pixels(image, &stride);
        HDC memory = CreateCompatibleDC(dc);
        HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(image));
        BitBlt(dc, destX, destY, pw, ph, memory, 0, 0, SRCCOPY);
        SelectObject(memory, old);
        DeleteDC(memory);
    }
    CGImageRelease(image);
}

- (void)paintFace:(CGContextRef)context width:(CGFloat)w height:(CGFloat)h state:(UINT)state {
    (void)context;
    (void)w;
    (void)h;
    (void)state;
}

- (void)focusChanged:(BOOL)focused { (void)focused; }
- (void)nativePart:(HWND)part paintedInto:(HDC)dc {
    (void)part;
    (void)dc;
}
- (BOOL)nativeKey:(WPARAM)key {
    (void)key;
    return NO;
}
- (BOOL)ownMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    (void)message;
    (void)wparam;
    (void)lparam;
    (void)result;
    return NO;
}
- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    (void)message;
    (void)wparam;
    (void)lparam;
    (void)result;
    return NO;
}
- (RECT)nativeRectForFrame:(RECT)frame scale:(double)scale {
    (void)scale;
    return frame;
}
- (void)fontChanged {}
- (void)themeChanged {}
- (int)clipTolerance {
    return 0;
}
- (BOOL)keyBeforeWindow:(WPARAM)key {
    (void)key;
    return NO;
}
- (void)focusedByProgram {}
- (BOOL)keyGoesToControl {
    return NO;
}

- (BOOL)isTabStop {
    return _cr_win32_control_is_tab_stop(self);
}
- (NSArray<_CRWin32Control *> *)groupByPlace {
    return nil;
}
- (BOOL)isChosen {
    return NO;
}
- (void)choose {}

/* The part of the frame of the peer which its ancestors leave visible, in points of the root; NO: none */
static BOOL _cr_visible_part(_CRWin32View *v, int x, int y, RECT *out) {
    out->left = x;
    out->top = y;
    out->right = x + v->width;
    out->bottom = y + v->height;
    for (_CRWin32View *p = v->parent; p; p = p->parent) {
        if (p->width <= 0 || p->height <= 0) return NO; /* (nothing in it is laid out) */
        if (!_cr_win32_view_clips_children(p)) continue;
        int px, py;
        _cr_win32_view_origin(p, &px, &py);
        if (out->left < px) out->left = px;
        if (out->top < py) out->top = py;
        if (out->right > px + p->width) out->right = px + p->width;
        if (out->bottom > py + p->height) out->bottom = py + p->height;
    }
    return out->right > out->left && out->bottom > out->top;
}

/* Where the native control is to be in its window, and what is different now */
typedef struct {
    RECT now, wanted; /* its place, in pixels of the window */
    BOOL stays;       /* it has the wanted one */
    BOOL shown, wasShown;
    BOOL cut, cutsAnew; /* it shows in part, the rectangle below; another part than now */
    RECT rest;          /* in pixels of the control */
} _CRNativePlace;

static _CRNativePlace _cr_native_place(_CRWin32Control *c, _CRWin32Window *w, double scale, int px, int py, BOOL shown) {
    _CRNativePlace p;
    memset(&p, 0, sizeof(p));
    /* (floor: a control which is partly outside of the window has negative numbers) */
    RECT frame = { (LONG)floor(px * scale + 0.5), (LONG)floor(py * scale + 0.5),
                   (LONG)floor((px + c->width) * scale + 0.5), (LONG)floor((py + c->height) * scale + 0.5) };
    RECT part;
    BOOL inside = _cr_visible_part(c, px, py, &part);
    RECT r = p.wanted = [c nativeRectForFrame:frame scale:scale];
    GetWindowRect(c->hwnd, &p.now);
    MapWindowPoints(NULL, w->hwnd, (POINT *)&p.now, 2);
    p.stays = EqualRect(&p.now, &c->placed) && EqualRect(&r, &c->placeAsked);
    p.shown = shown && !c->inert && inside;
    /* (ShowWindow tells nothing about a window whose parent is hidden: its own style does) */
    p.wasShown = (GetWindowLongPtrW(c->hwnd, GWL_STYLE) & WS_VISIBLE) != 0;
    if (!p.shown) return p;
    /* An edge which the ancestors do not cut (or by no more than the peer tolerates) leaves the window's own edge
       visible, which may lie outside of the frame (a pop-up button is taller than the frame it was given): only
       a cut edge is clipped, at the place where the cut is */
    int tolerance = [c clipTolerance];
    BOOL cutLeft = part.left - px > tolerance, cutTop = part.top - py > tolerance,
         cutRight = px + c->width - part.right > tolerance, cutBottom = py + c->height - part.bottom > tolerance;
    p.cut = cutLeft || cutTop || cutRight || cutBottom;
    p.rest = (RECT){ cutLeft ? (LONG)(part.left * scale + 0.5) - r.left : 0,
                     cutTop ? (LONG)(part.top * scale + 0.5) - r.top : 0,
                     cutRight ? (LONG)(part.right * scale + 0.5) - r.left : r.right - r.left,
                     cutBottom ? (LONG)(part.bottom * scale + 0.5) - r.top : r.bottom - r.top };
    RECT before;
    BOOL wasCut = GetWindowRgnBox(c->hwnd, &before) != ERROR;
    p.cutsAnew = !p.stays || p.cut != wasCut || (p.cut && !EqualRect(&before, &p.rest));
    return p;
}

- (CRNativeChange)nativeChangeAtScale:(double)scale x:(int)px y:(int)py shown:(BOOL)shown {
    _CRWin32Window *w = _cr_win32_view_window(self);
    if (!hwnd || !w || !w->hwnd) return CRNativeStays;
    _CRNativePlace p = _cr_native_place(self, w, scale, px, py, shown);
    if (GetParent(hwnd) != w->hwnd) return p.shown ? CRNativeComesOrGoes : CRNativeStays;
    if (p.shown != p.wasShown) return CRNativeComesOrGoes;
    return p.shown && (!p.stays || p.cutsAnew) ? CRNativeMoves : CRNativeStays;
}

/* As ShowWindow, but nothing of it is on the screen */
static void _cr_show_quietly(HWND hwnd, BOOL shown) {
    if (!shown && (GetFocus() == hwnd || IsChild(hwnd, GetFocus()))) SetFocus(GetParent(hwnd));
    SetWindowPos(hwnd, NULL, 0, 0, 0, 0,
                 (shown ? SWP_SHOWWINDOW : SWP_HIDEWINDOW) | SWP_NOREDRAW | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                     SWP_NOACTIVATE);
}

- (void)syncNativeAtScale:(double)scale x:(int)px y:(int)py shown:(BOOL)shown {
    if (!hwnd) return;
    _CRWin32Window *w = _cr_win32_view_window(self);
    if (!w || !w->hwnd) return;
    if (GetParent(hwnd) != w->hwnd) SetParent(hwnd, w->hwnd);
    _cr_win32_native_apply_font(self, scale);
    _cr_win32_native_update_look(self);
    BOOL quiet = w->quiet;
    _CRNativePlace p = _cr_native_place(self, w, scale, px, py, shown);
    if (quiet && (p.shown != p.wasShown || (p.shown && (!p.stays || p.cutsAnew)))) {
        if (p.wasShown) _cr_win32_places_add(&w->uncovered, p.now);
        if (p.shown) [w->arrived addObject:self];
    }
    /* A control which stays where it is, cut as before, is left alone: both calls below would have it painted again, and
       every step of a window which changes its size lays all of them out */
    if (!p.stays) {
        const RECT *r = &p.wanted;
        SetWindowPos(hwnd, NULL, r->left, r->top, r->right - r->left, r->bottom - r->top,
                     SWP_NOZORDER | SWP_NOACTIVATE | (quiet ? SWP_NOREDRAW : 0));
        GetWindowRect(hwnd, &placed);
        MapWindowPoints(NULL, w->hwnd, (POINT *)&placed, 2);
        placeAsked = *r;
    }
    /* the system owns the region from now on */
    if (p.cutsAnew) SetWindowRgn(hwnd, p.cut ? CreateRectRgnIndirect(&p.rest) : NULL, !quiet);
    if (p.wasShown == p.shown) return;
    if (quiet) _cr_show_quietly(hwnd, p.shown);
    else ShowWindow(hwnd, p.shown ? SW_SHOWNA : SW_HIDE);
}

- (void)parkNative {
    if (!hwnd) return;
    ShowWindow(hwnd, SW_HIDE);
    SetParent(hwnd, _cr_parking());
    if (background) DeleteObject(background);
    background = NULL;
}

@end

void _cr_win32_native_park_leaving(_CRWin32Window *w) {
    NSArray<_CRWin32View *> *leaving = w->leaving;
    w->leaving = nil;
    for (_CRWin32View *v in leaving) {
        /* (it came back, or is in another window already) */
        if (!v->hwnd || GetParent(v->hwnd) != w->hwnd || _cr_win32_view_window(v) == w) continue;
        if (w->quiet) {
            RECT place;
            GetWindowRect(v->hwnd, &place);
            MapWindowPoints(NULL, w->hwnd, (POINT *)&place, 2);
            _cr_win32_places_add(&w->uncovered, place);
            _cr_show_quietly(v->hwnd, NO);
        }
        [v parkNative];
    }
}

#endif /* _WIN32 */
