/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The About panel on Windows (backend/_crb_app.h): a window of its own with the program's icon, name and version, the
 * credits (_CRAboutCredits.m) in a read only rich edit control, and the copyright. The other parts are static controls.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../backend/_crb_app.h"
#import "../backend/_crb_theme.h"
#import "../_CRAboutCredits.h"
#import "../../Foundation/_CRLocalization.h"
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <richedit.h>
#include <stdlib.h>
#include <wchar.h>

#define CR_ABOUT_DARK_MODE 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */

/* In points */
enum {
    CRAboutWidth = 320,
    CRAboutHeight = 380, /* with credits, which take what the rest leaves, but no less than... */
    CRAboutCreditsHeight = 170,
    CRAboutIconSize = 64,
};

/* The one panel; window is NULL while there is none */
static struct {
    HWND window, icon, name, version, topLine, credits, bottomLine, copyright;
    HFONT nameFont, versionFont, copyrightFont;
    HBRUSH background;
    HICON image;
    int scrollerLook; /* of the credits */
} g_about;
static NSAttributedString *g_credits;
static NSImage *g_icon; /* the "ApplicationIcon" option; nil: the icon of the program's file */

static COLORREF _cr_about_color(CRThemeRGB c) {
    return RGB((int)(c.r * 255 + 0.5), (int)(c.g * 255 + 0.5), (int)(c.b * 255 + 0.5));
}

static HFONT _cr_about_font(int size, int weight, UINT dpi) {
    WCHAR *family = _cr_win32_wstring(_crb_system_font_family());
    HFONT font = CreateFontW(-MulDiv(size, (int)dpi, 96), 0, 0, 0, weight, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                             OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY, DEFAULT_PITCH, family);
    free(family);
    return font;
}

static HWND _cr_about_child(const WCHAR *className, NSString *text, DWORD style, int identifier) {
    WCHAR *title = _cr_win32_wstring(text ?: @"");
    HWND child = CreateWindowExW(0, className, title, WS_CHILD | WS_VISIBLE | style, 0, 0, 0, 0, g_about.window,
                                 (HMENU)(INT_PTR)identifier, GetModuleHandleW(NULL), NULL);
    free(title);
    return child;
}

/* The height of a static control's text, wrapped to the width */
static int _cr_about_text_height(HWND control, HFONT font, int width) {
    int length = GetWindowTextLengthW(control);
    WCHAR *text = calloc((size_t)length + 1, sizeof(WCHAR));
    GetWindowTextW(control, text, length + 1);
    HDC dc = GetDC(control);
    HGDIOBJ old = SelectObject(dc, font);
    RECT r = { 0, 0, width, 0 };
    DrawTextW(dc, text, -1, &r, DT_CALCRECT | DT_CENTER | DT_WORDBREAK | DT_NOPREFIX);
    SelectObject(dc, old);
    ReleaseDC(control, dc);
    free(text);
    return r.bottom;
}

/* Puts the credits into the control. The ranges of the attributed string are UTF-16 ranges of its string, the same
   units as the control's, but a line end is one unit there ("\r\n" is one). */
static void _cr_about_set_credits(UINT dpi) {
    HWND edit = g_about.credits;
    WCHAR *text = _cr_win32_wstring(g_credits.string);
    size_t length = wcslen(text), units = 0;
    LONG *at = calloc(length + 1, sizeof(*at)); /* where each UTF-16 unit of the string is in the control */
    for (size_t i = 0; i < length; i++) {
        at[i] = (LONG)units;
        if (text[i] == L'\r' && text[i + 1] == L'\n') continue; /* the "\n" takes its place */
        text[units++] = text[i];
    }
    at[length] = (LONG)units;
    text[units] = 0;
    SetWindowTextW(edit, text);

    CHARFORMAT2W format;
    memset(&format, 0, sizeof(format));
    format.cbSize = sizeof(format);
    format.dwMask = CFM_FACE | CFM_SIZE | CFM_COLOR | CFM_CHARSET | CFM_BOLD | CFM_ITALIC;
    format.bCharSet = DEFAULT_CHARSET;
    /* 12 points of 1/96 inch, in twips of the DPI the control converts them with */
    format.yHeight = MulDiv(12 * 15, (int)dpi, (int)GetDpiForSystem());
    format.crTextColor = _cr_about_color(_crb_theme()->viewForeground);
    WCHAR *family = _cr_win32_wstring(_crb_system_font_family());
    wcsncpy(format.szFaceName, family, LF_FACESIZE - 1);
    free(family);
    SendMessageW(edit, EM_SETCHARFORMAT, SCF_ALL, (LPARAM)&format);

    /* the traits of the font of each run (the family and the size are the panel's) */
    [g_credits enumerateAttribute:NSFontAttributeName
                          inRange:NSMakeRange(0, g_credits.length)
                          options:0
                       usingBlock:^(id font, NSRange range, BOOL *stop) {
                           (void)stop;
                           if (![font isKindOfClass:[NSFont class]] || range.location + range.length > length) return;
                           CHARFORMAT2W run;
                           memset(&run, 0, sizeof(run));
                           run.cbSize = sizeof(run);
                           run.dwMask = CFM_BOLD | CFM_ITALIC;
                           run.dwEffects = ([font isBold] ? CFE_BOLD : 0) | ([font isItalic] ? CFE_ITALIC : 0);
                           if (!run.dwEffects) return; /* the base format is regular */
                           SendMessageW(edit, EM_SETSEL, (WPARAM)at[range.location],
                                        (LPARAM)at[range.location + range.length]);
                           SendMessageW(edit, EM_SETCHARFORMAT, SCF_SELECTION, (LPARAM)&run);
                       }];
    SendMessageW(edit, EM_SETSEL, 0, 0);
    free(at);
    free(text);
}

/* Makes the fonts and the icon for the DPI of the window, places the controls and sizes the window */
static void _cr_about_layout(void) {
    UINT dpi = GetDpiForWindow(g_about.window);
#define PX(points) MulDiv((points), (int)dpi, 96)
    HFONT *fonts[3] = { &g_about.nameFont, &g_about.versionFont, &g_about.copyrightFont };
    for (int i = 0; i < 3; i++) {
        if (*fonts[i]) DeleteObject(*fonts[i]);
    }
    g_about.nameFont = _cr_about_font(16, FW_BOLD, dpi);
    g_about.versionFont = _cr_about_font(12, FW_NORMAL, dpi);
    g_about.copyrightFont = _cr_about_font(11, FW_NORMAL, dpi);

    int width = PX(CRAboutWidth), margin = PX(16), inner = width - 2 * margin, y = margin;

    /* the icon of the options, else that of the program's file, if it has one */
    if (g_about.image) DestroyIcon(g_about.image);
    g_about.image = NULL;
    CGImageRef picture = g_icon ? [g_icon CGImageForProposedRect:NULL context:nil hints:nil] : NULL;
    if (picture) {
        g_about.image = _cr_win32_icon_of_image(picture, PX(CRAboutIconSize), PX(CRAboutIconSize));
    } else {
        WCHAR program[MAX_PATH];
        GetModuleFileNameW(NULL, program, MAX_PATH);
        HICON image = NULL;
        if (PrivateExtractIconsW(program, 0, PX(CRAboutIconSize), PX(CRAboutIconSize), &image, NULL, 1, 0) == 1) {
            g_about.image = image;
        }
    }
    ShowWindow(g_about.icon, g_about.image ? SW_SHOWNA : SW_HIDE);
    if (g_about.image) {
        SendMessageW(g_about.icon, STM_SETICON, (WPARAM)g_about.image, 0);
        MoveWindow(g_about.icon, margin, y, inner, PX(CRAboutIconSize), TRUE);
        y += PX(CRAboutIconSize + 10);
    }

    HWND labels[2] = { g_about.name, g_about.version };
    HFONT labelFonts[2] = { g_about.nameFont, g_about.versionFont };
    for (int i = 0; i < 2; i++) {
        if (!labels[i]) continue;
        SendMessageW(labels[i], WM_SETFONT, (WPARAM)labelFonts[i], TRUE);
        int height = _cr_about_text_height(labels[i], labelFonts[i], inner);
        MoveWindow(labels[i], margin, y, inner, height, TRUE);
        y += height + PX(4);
    }
    y += PX(8);

    int copyrightHeight = 0, bottom = 0;
    if (g_about.copyright) {
        SendMessageW(g_about.copyright, WM_SETFONT, (WPARAM)g_about.copyrightFont, TRUE);
        copyrightHeight = _cr_about_text_height(g_about.copyright, g_about.copyrightFont, inner);
        bottom = PX(2 + 10) + copyrightHeight + PX(12);
    }

    if (g_about.credits) {
        MoveWindow(g_about.topLine, 0, y, width, PX(2), TRUE);
        y += PX(2);
        int height = PX(CRAboutHeight) - y - bottom;
        if (height < PX(CRAboutCreditsHeight)) height = PX(CRAboutCreditsHeight);
        MoveWindow(g_about.credits, 0, y, width, height, TRUE);
        RECT text;
        GetClientRect(g_about.credits, &text);
        InflateRect(&text, -PX(14), -PX(10));
        SendMessageW(g_about.credits, EM_SETRECT, 0, (LPARAM)&text);
        _cr_about_set_credits(dpi);
        y += height;
    }

    if (g_about.copyright) {
        MoveWindow(g_about.bottomLine, 0, y, width, PX(2), TRUE);
        MoveWindow(g_about.copyright, margin, y + PX(12), inner, copyrightHeight, TRUE);
        y += bottom;
    }

    RECT outer = { 0, 0, width, y };
    AdjustWindowRectExForDpi(&outer, (DWORD)GetWindowLongPtrW(g_about.window, GWL_STYLE), FALSE, 0, dpi);
    SetWindowPos(g_about.window, NULL, 0, 0, outer.right - outer.left, outer.bottom - outer.top,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    InvalidateRect(g_about.window, NULL, TRUE);
#undef PX
}

/* Escape closes the panel also while the credits have the focus */
static LRESULT CALLBACK _cr_about_credits_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                               DWORD_PTR data) {
    (void)id;
    (void)data;
    if (message == WM_KEYDOWN && wparam == VK_ESCAPE) {
        PostMessageW(GetParent(hwnd), WM_CLOSE, 0, 0);
        return 0;
    }
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

/* The lines above and below the credits: the system's etched line has a white part, which is too bright in the dark theme.
   There it is one line in the colour of separators. (The system's one is the frame of the control.) */
static LRESULT CALLBACK _cr_about_line_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                            DWORD_PTR data) {
    (void)id;
    (void)data;
    if ((message != WM_PAINT && message != WM_NCPAINT) || !_cr_win32_dark_controls()) {
        return DefSubclassProc(hwnd, message, wparam, lparam);
    }
    if (message == WM_PAINT) ValidateRect(hwnd, NULL);
    CGFloat r, g, b, a;
    [NSColor.separatorColor getRed:&r green:&g blue:&b alpha:&a];
    RECT line;
    GetWindowRect(hwnd, &line);
    OffsetRect(&line, -line.left, -line.top);
    HDC dc = GetWindowDC(hwnd);
    FillRect(dc, &line, g_about.background);
    line.bottom = MulDiv(1, (int)GetDpiForWindow(hwnd), 96);
    HBRUSH brush = (HBRUSH)GetStockObject(DC_BRUSH);
    SetDCBrushColor(dc, _cr_about_color((CRThemeRGB){ r, g, b }));
    FillRect(dc, &line, brush);
    ReleaseDC(hwnd, dc);
    return 0;
}

static HWND _cr_about_line(void) {
    HWND line = _cr_about_child(L"STATIC", nil, SS_ETCHEDHORZ, 0);
    SetWindowSubclass(line, _cr_about_line_proc, 1, 0);
    return line;
}

static LRESULT CALLBACK _cr_about_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    switch (message) {
        case WM_CLOSE:
            DestroyWindow(hwnd);
            return 0;
        case WM_KEYDOWN:
            if (wparam == VK_ESCAPE) {
                DestroyWindow(hwnd);
                return 0;
            }
            break;
        case WM_ERASEBKGND: {
            RECT client;
            GetClientRect(hwnd, &client);
            FillRect((HDC)wparam, &client, g_about.background);
            return 1;
        }
        case WM_CTLCOLORSTATIC:
            SetTextColor((HDC)wparam, _cr_about_color(_crb_theme()->windowForeground));
            SetBkColor((HDC)wparam, _cr_about_color(_crb_theme()->windowBackground));
            return (LRESULT)g_about.background;
        case WM_DPICHANGED: {
            const RECT *r = (const RECT *)lparam;
            SetWindowPos(hwnd, NULL, r->left, r->top, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
            _cr_about_layout();
            return 0;
        }
        case WM_DESTROY:
            /* (also with its owner) */
            DeleteObject(g_about.nameFont);
            DeleteObject(g_about.versionFont);
            DeleteObject(g_about.copyrightFont);
            DeleteObject(g_about.background);
            if (g_about.image) DestroyIcon(g_about.image);
            memset(&g_about, 0, sizeof(g_about));
            g_credits = nil;
            g_icon = nil;
            return 0;
        default:
            break;
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
}

/* The title bar, the background and the background of the credits; their text has its colour from the layout */
static void _cr_about_apply_theme(void) {
    WINBOOL dark = _crb_theme()->dark;
    DwmSetWindowAttribute(g_about.window, CR_ABOUT_DARK_MODE, &dark, sizeof(dark));
    if (g_about.background) DeleteObject(g_about.background);
    g_about.background = CreateSolidBrush(_cr_about_color(_crb_theme()->windowBackground));
    if (g_about.credits) {
        _cr_win32_give_scroller_look(g_about.credits, &g_about.scrollerLook);
        SendMessageW(g_about.credits, EM_SETBKGNDCOLOR, 0, (LPARAM)_cr_about_color(_crb_theme()->viewBackground));
    }
}

void _cr_win32_about_theme_changed(void) {
    if (!g_about.window) return;
    _cr_about_apply_theme();
    if (g_about.credits) _cr_about_set_credits(GetDpiForWindow(g_about.window));
    RedrawWindow(g_about.window, NULL, NULL, RDW_FRAME | RDW_ERASE | RDW_INVALIDATE | RDW_ALLCHILDREN);
}

/* The program's file name without its extension */
static NSString *_cr_about_program_name(void) {
    WCHAR path[MAX_PATH];
    GetModuleFileNameW(NULL, path, MAX_PATH);
    WCHAR *name = wcsrchr(path, L'\\');
    name = name ? name + 1 : path;
    WCHAR *extension = wcsrchr(name, L'.');
    if (extension) *extension = 0;
    char utf8[MAX_PATH * 3] = { 0 };
    WideCharToMultiByte(CP_UTF8, 0, name, -1, utf8, (int)sizeof(utf8) - 1, NULL, NULL);
    return [NSString stringWithUTF8String:utf8];
}

/* In the middle of the owner, or of the work area of its monitor without one */
static void _cr_about_center(HWND owner) {
    RECT around, panel;
    MONITORINFO monitor = { .cbSize = sizeof(monitor) };
    GetMonitorInfoW(MonitorFromWindow(owner ? owner : g_about.window, MONITOR_DEFAULTTOPRIMARY), &monitor);
    if (!owner || IsIconic(owner) || !GetWindowRect(owner, &around)) around = monitor.rcWork;
    GetWindowRect(g_about.window, &panel);
    int width = panel.right - panel.left, height = panel.bottom - panel.top;
    int x = (around.left + around.right - width) / 2, y = (around.top + around.bottom - height) / 2;
    if (x + width > monitor.rcWork.right) x = monitor.rcWork.right - width;
    if (y + height > monitor.rcWork.bottom) y = monitor.rcWork.bottom - height;
    if (x < monitor.rcWork.left) x = monitor.rcWork.left;
    if (y < monitor.rcWork.top) y = monitor.rcWork.top;
    SetWindowPos(g_about.window, NULL, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

void _crb_app_show_about_panel(NSDictionary *options) {
    if (g_about.window) {
        ShowWindow(g_about.window, SW_RESTORE);
        SetForegroundWindow(g_about.window);
        return;
    }
    CR_ACTCTX_SCOPE;
    static ATOM atom;
    if (!atom) {
        LoadLibraryW(L"msftedit.dll"); /* registers the rich edit class */
        WNDCLASSW cls = { 0 };
        cls.lpfnWndProc = _cr_about_proc;
        cls.hInstance = GetModuleHandleW(NULL);
        cls.hCursor = LoadCursorW(NULL, MAKEINTRESOURCEW(32512)); /* IDC_ARROW */
        cls.lpszClassName = CR_ABOUT_WINDOW_CLASS;
        atom = RegisterClassW(&cls);
        if (!atom) return;
    }
    HWND owner = GetActiveWindow();
    RECT at = { 0, 0, 0, 0 };
    if (owner) GetWindowRect(owner, &at); /* made on the owner's monitor, for its DPI */
    g_about.window = CreateWindowExW(0, CR_ABOUT_WINDOW_CLASS, L"", WS_CAPTION | WS_SYSMENU | WS_CLIPCHILDREN,
                                     at.left, at.top, 0, 0, owner, NULL, GetModuleHandleW(NULL), NULL);
    if (!g_about.window) return;
    _cr_about_apply_theme();

    id icon = options[@"ApplicationIcon"];
    g_icon = [icon isKindOfClass:[NSImage class]] ? icon : nil;
    g_about.icon = _cr_about_child(L"STATIC", nil, SS_ICON | SS_REALSIZEIMAGE | SS_CENTERIMAGE, CRAboutIconID);
    DWORD label = SS_CENTER | SS_NOPREFIX;
    NSString *name = options[@"ApplicationName"] ?: _cr_about_program_name();
    if (name.length > 0) g_about.name = _cr_about_child(L"STATIC", name, label, CRAboutNameID);
    NSString *version = options[@"ApplicationVersion"] ?: options[@"Version"];
    if (version.length > 0) {
        NSString *text = [NSString stringWithFormat:_CRLocalized(@"Version %@"), version];
        g_about.version = _cr_about_child(L"STATIC", text, label, CRAboutVersionID);
    }
    g_credits = _CRAboutCredits(options);
    if (g_credits.length > 0) {
        g_about.topLine = _cr_about_line();
        g_about.credits = _cr_about_child(MSFTEDIT_CLASS, nil,
                                          WS_VSCROLL | WS_TABSTOP | ES_MULTILINE | ES_READONLY | ES_AUTOVSCROLL,
                                          CRAboutCreditsID);
        SetWindowSubclass(g_about.credits, _cr_about_credits_proc, 1, 0);
        _cr_win32_give_scroller_look(g_about.credits, &g_about.scrollerLook);
        SendMessageW(g_about.credits, EM_SETBKGNDCOLOR, 0, (LPARAM)_cr_about_color(_crb_theme()->viewBackground));
    }
    NSString *copyright = options[@"Copyright"];
    if (copyright.length > 0) {
        g_about.bottomLine = _cr_about_line();
        g_about.copyright = _cr_about_child(L"STATIC", copyright, label, CRAboutCopyrightID);
    }

    _cr_about_layout();
    _cr_about_center(owner);
    ShowWindow(g_about.window, SW_SHOW);
    SetFocus(g_about.window);
}

#endif /* _WIN32 */
