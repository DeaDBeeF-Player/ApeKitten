/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The Win32 side of a window (backend/_crb_window.h): one HWND, whose views are painted into a back buffer. Sizes given
 * by the shared code are points of the client area; the window is that of the monitor's DPI (per monitor v2, see the
 * application manifest). The mouse and the keys are in CRInput.m.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "_cr_win32_control.h"
#import "_cr_win32_drag.h"
#import "../backend/_crb_image.h"
#import "../backend/_crb_theme.h"
#import "../_CRMenuBarVisibility.h"
#import "../_CRToolbar.h"
#include <dwmapi.h>
#include <shellscalingapi.h>

#define CR_WM_LAYOUT (WM_APP + 16)
#define CR_WM_ENTER_MENU (WM_APP + 47) /* the keyboard goes into the native menu bar */
#define CR_WINDOW_CLASS L"ApeKittenWindow"
#define CR_POPOVER_CLASS L"ApeKittenPopover"
#define CR_POPUP_CLASS L"ApeKittenPopup"

/* (DWMWA_USE_IMMERSIVE_DARK_MODE, which older headers lack) */
#define CR_DWM_DARK_MODE 20

@implementation _CRWin32Window
- (instancetype)init {
    self = [super init];
    if (self) {
        static unsigned last;
        if (!++last) last = 1;
        serial = last;
    }
    return self;
}

- (void)dealloc {
    if (back) CGImageRelease(back);
}
@end

/* The window whose views the pointer was over last: where -[NSCursor set] puts its cursor */
static __weak _CRWin32Window *g_cursorWindow;

static _CRWin32Window *_cr_peer(CRWindowPeer peer) {
    return (__bridge _CRWin32Window *)peer;
}

static NSWindow *_cr_nswindow(_CRWin32Window *w) {
    return w->nsWindow ? (__bridge NSWindow *)w->nsWindow : nil;
}

_CRWin32Window *_cr_win32_window_peer(NSWindow *window) {
    return _cr_peer([window _windowPeer]);
}

HWND _cr_win32_window_hwnd(NSWindow *window) {
    _CRWin32Window *w = _cr_win32_window_peer(window);
    return w ? w->hwnd : NULL;
}

double _cr_win32_window_scale(_CRWin32Window *w) {
    if (w && w->fixedScale > 0) return w->fixedScale;
    UINT dpi = w && w->hwnd ? GetDpiForWindow(w->hwnd) : 0;
    return dpi ? dpi / 96.0 : 1.0;
}

static int _cr_pixels(_CRWin32Window *w, int points) {
    return (int)(points * _cr_win32_window_scale(w) + 0.5);
}

static int _cr_points(_CRWin32Window *w, int pixels) {
    return (int)(pixels / _cr_win32_window_scale(w) + 0.5);
}

/* The size of the whole window for a size of its client area, both in pixels */
static SIZE _cr_outer_size(_CRWin32Window *w, int width, int height) {
    RECT r = { 0, 0, width, height };
    AdjustWindowRectExForDpi(&r, (DWORD)GetWindowLongPtrW(w->hwnd, GWL_STYLE), GetMenu(w->hwnd) != NULL,
                             (DWORD)GetWindowLongPtrW(w->hwnd, GWL_EXSTYLE), GetDpiForWindow(w->hwnd));
    SIZE size = { r.right - r.left, r.bottom - r.top };
    return size;
}

/* The smallest client area the content and the toolbar ask for, in points: the content's constraints', as GTK keeps to
   them, and the width of the toolbar's items. The height is the one for a client area `across` wide (text which wraps
   needs less of it in a wide window). */
static void _cr_content_minimum(_CRWin32Window *w, int across, int *width, int *height) {
    *width = 0;
    *height = 0;
    int bar = 0;
    if (w->toolbar) _crb_view_measure((__bridge CRViewPeer)w->toolbar, NO, -1, &bar, NULL);
    if (!w->content) {
        *width = bar;
        return;
    }
    CRViewPeer content = (__bridge CRViewPeer)w->content;
    BOOL kept = _cr_win32_keep_sizes(YES);
    if (!kept) _cr_win32_sizes_changed(); /* (what was kept by the last layout may be old) */
    _crb_view_measure(content, NO, -1, width, NULL);
    if (bar > *width) *width = bar;
    if (across < *width) across = *width;
    _crb_view_measure(content, YES, across > 0 ? across : -1, height, NULL);
    _cr_win32_keep_sizes(kept);
    if (*height > 0) *height += (int)_crb_window_chrome_height((__bridge CRWindowPeer)w);
}

/* The width of the menu bar in one line, in pixels; 0 without one */
static int _cr_menu_bar_width(HWND hwnd) {
    HMENU bar = GetMenu(hwnd);
    int items = bar ? GetMenuItemCount(bar) : 0, width = 0;
    for (int i = 0; i < items; i++) {
        RECT r;
        if (GetMenuItemRect(hwnd, bar, (UINT)i, &r)) width += r.right - r.left;
    }
    return width;
}

/* --- Layout and painting --- */

static BOOL _cr_window_paint_back(_CRWin32Window *w);
static void _cr_window_copy_back(_CRWin32Window *w, HDC dc);
static void _cr_client_rect(_CRWin32Window *w, RECT *client);
static void _cr_window_show_layout(_CRWin32Window *w, BOOL slides);
static void _cr_window_put_picture(_CRWin32Window *w);
static BOOL _cr_window_show_ahead(_CRWin32Window *w);
static BOOL _cr_window_fit(_CRWin32Window *w);

/* The height of the menu bar which is a view */
static int _cr_menu_view_height(_CRWin32Window *w) {
    int height = 0;
    if (w->menuView && !w->menuHidden) _crb_view_measure((__bridge CRViewPeer)w->menuView, YES, -1, NULL, &height);
    return height;
}

/* All of the window, from its size on */
static void _cr_window_layout_whole(_CRWin32Window *w) {
    int pass = 0;
    do {
        w->layoutAgain = NO;
        RECT client;
        _cr_client_rect(w, &client);
        int width = _cr_points(w, client.right), height = _cr_points(w, client.bottom);
        if (w->content && width > 0 && height > 0 && !IsZoomed(w->hwnd) && !IsIconic(w->hwnd) && !w->fullScreen &&
            !w->popup) {
            int minW, minH;
            _cr_content_minimum(w, width, &minW, &minH);
            if (minW > width || minH > height) {
                int wide = _cr_pixels(w, minW > width ? minW : width), high = _cr_pixels(w, minH > height ? minH : height);
                if (w->ahead) {
                    w->aheadSize = (SIZE){ wide, high };
                } else {
                    SIZE outer = _cr_outer_size(w, wide, high);
                    SetWindowPos(w->hwnd, NULL, 0, 0, outer.cx, outer.cy, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
                }
                _cr_client_rect(w, &client);
                width = _cr_points(w, client.right);
                height = _cr_points(w, client.bottom);
            }
        }
        w->root->width = width;
        w->root->height = height;
        int chrome = (int)_crb_window_chrome_height((__bridge CRWindowPeer)w);
        int menu = _cr_menu_view_height(w);
        if (w->menuView && !w->menuHidden) _crb_view_place((__bridge CRViewPeer)w->menuView, 0, 0, width, menu);
        if (w->toolbar) _crb_view_place((__bridge CRViewPeer)w->toolbar, 0, menu, width, chrome - menu);
        if (w->content) {
            _crb_view_place((__bridge CRViewPeer)w->content, 0, chrome, width,
                            height > chrome ? height - chrome : 0);
        }
        _cr_win32_view_layout(w->root);
    } while (w->layoutAgain && ++pass < 4);
    w->layoutAgain = NO;
}

/* What asked for a layout which changes nothing around it, as far as it was not laid out since */
static void _cr_window_layout_parts(_CRWin32Window *w) {
    NSArray<_CRWin32View *> *parts = w->layoutParts;
    w->layoutParts = nil;
    for (_CRWin32View *v in parts) {
        if (!v->layoutAsked || _cr_win32_view_window(v) != w || !_crb_view_is_visible((__bridge CRViewPeer)v)) continue;
        _cr_win32_view_layout(v);
    }
}

static void _cr_window_layout(_CRWin32Window *w, BOOL whole) {
    if (!w->hwnd || w->inLayout) return;
    w->inLayout = YES;
    BOOL kept = _cr_win32_keep_sizes(YES);
    /* (a step of a sliding pane changes no size which was not said to have changed) */
    BOOL slides = w->slidingPane != nil;
    if (!kept && !slides) _cr_win32_sizes_changed();
    w->layoutWhole = NO;
    w->layoutAgain = NO;
    for (int pass = 0; pass < 4 && (whole || w->layoutParts); pass++) {
        if (whole) _cr_window_layout_whole(w);
        else _cr_window_layout_parts(w);
        whole = w->layoutAgain;
    }
    w->layoutAgain = NO;
    w->layoutParts = nil;
    _cr_win32_keep_sizes(kept);
    w->inLayout = NO;
    w->slidingPane = nil;
    if (w->ahead) return; /* (_cr_window_resize shows it) */
    _cr_window_show_layout(w, slides);
}

/* What was laid out goes to the screen: the native controls get their places, and what is around them is painted.
   The system can show the window at any moment, and shows a control as soon as it is told of its place, but WM_PAINT comes
   only when nothing else is waiting. So when a control changes, the window is painted here, the back buffer first: the
   time between the move of the children and the pixels around them is then only that of a copy.
   When controls come or go, as with another page of a tab view, there can be many of them, and they need their time to be
   painted. Then they change without a trace on the screen (SWP_NOREDRAW), and a picture of the window with them is put
   there in one piece. Afterwards they are painted as always, over their own picture. */
static void _cr_window_show_layout(_CRWin32Window *w, BOOL slides) {
    double scale = _cr_win32_window_scale(w);
    CRNativeChange change = CRNativeStays;
    if (_cr_win32_window_keeps_picture(w)) {
        if (w->leaving.count) change = CRNativeComesOrGoes;
        else if (!slides) change = _cr_win32_view_native_change(w->root, scale, 0, 0, YES);
    }
    /* (while the pointer drags, the next motion is always waiting) */
    BOOL now = (w->pressActive || w->animated || slides || w->backReady || change != CRNativeStays) && !w->painting &&
               !w->layered && IsWindowVisible(w->hwnd);
    if (now && !w->backReady) w->backReady = _cr_window_paint_back(w);
    BOOL quiet = now && w->backReady && change == CRNativeComesOrGoes;
    if (quiet) {
        w->quiet = YES;
        w->uncovered.count = 0;
        w->arrived = [NSMutableArray array];
    }
    _cr_win32_native_park_leaving(w);
    _cr_win32_view_sync_native(w->root, scale, 0, 0, YES);
    HWND below = NULL;
    _cr_win32_view_stack_native(w->root, w->hwnd, &below);
    w->quiet = NO;
    if (w->layered) _cr_win32_window_invalidate(w);
    else _cr_win32_window_follow(w); /* (what has another place now is painted again, no more) */
    if (now) {
        if (w->backReady) _cr_win32_native_refresh(w);
        if (quiet) _cr_window_put_picture(w);
        RedrawWindow(w->hwnd, NULL, NULL, RDW_UPDATENOW | RDW_ALLCHILDREN);
    }
    w->backReady = NO;
    w->arrived = nil;
}

/* Puts what the back buffer has now, and the native controls which are new, on the screen with one copy */
static void _cr_window_put_picture(_CRWin32Window *w) {
    RECT client;
    GetClientRect(w->hwnd, &client);
    HRGN region = CreateRectRgn(0, 0, 0, 0);
    _CRWin32Places *lists[] = { &w->paintedPlaces, &w->uncovered };
    for (int l = 0; l < 2; l++) {
        for (int i = 0; i < lists[l]->count; i++) {
            HRGN place = CreateRectRgnIndirect(&lists[l]->rects[i]);
            CombineRgn(region, region, place, RGN_OR);
            DeleteObject(place);
            InvalidateRect(w->hwnd, &lists[l]->rects[i], FALSE); /* (the system was not told where a control has gone) */
        }
    }
    for (_CRWin32View *v in w->arrived) {
        RECT r;
        if (!v->hwnd) continue;
        GetWindowRect(v->hwnd, &r);
        MapWindowPoints(NULL, w->hwnd, (POINT *)&r, 2);
        HRGN place = CreateRectRgnIndirect(&r);
        CombineRgn(region, region, place, RGN_OR);
        DeleteObject(place);
        RedrawWindow(v->hwnd, NULL, NULL, RDW_FRAME | RDW_ERASE | RDW_INVALIDATE | RDW_ALLCHILDREN);
    }
    /* (with DCX_CACHE and without DCX_CLIPCHILDREN the child windows are not left out) */
    HDC dc = GetDCEx(w->hwnd, NULL, DCX_CACHE);
    HDC memory = dc ? CreateCompatibleDC(dc) : NULL;
    HBITMAP bitmap = memory ? CreateCompatibleBitmap(dc, client.right, client.bottom) : NULL;
    if (bitmap) {
        HGDIOBJ old = SelectObject(memory, bitmap);
        _cr_window_copy_back(w, memory);
        _cr_win32_native_print(w, memory, region);
        SelectClipRgn(dc, region);
        BitBlt(dc, 0, 0, client.right, client.bottom, memory, 0, 0, SRCCOPY);
        SelectClipRgn(dc, NULL);
        SelectObject(memory, old);
        DeleteObject(bitmap);
    }
    if (memory) DeleteDC(memory);
    if (dc) ReleaseDC(w->hwnd, dc);
    DeleteObject(region);
}

BOOL _cr_win32_window_keeps_picture(_CRWin32Window *w) {
    return w->hwnd && w->back && !w->popup && !w->layered && !w->destroying && !w->painting && IsWindowVisible(w->hwnd) &&
           !IsIconic(w->hwnd);
}

/* Gives the window another size (of the client area, in pixels) and the place it waits for. The views are laid out and
   painted for that size before the window has it, which takes the most time: the system would show the old picture in a
   window of the new size until then. WM_SIZE shows them. */
static void _cr_window_resize(_CRWin32Window *w, int width, int height) {
    RECT now;
    GetClientRect(w->hwnd, &now);
    BOOL other = now.right != width || now.bottom != height;
    if (other && _cr_win32_window_keeps_picture(w) && !w->inLayout && !w->ahead) {
        w->ahead = YES;
        w->aheadSize = (SIZE){ width, height };
        w->layoutPosted = NO;
        _cr_window_layout(w, YES);
        width = w->aheadSize.cx; /* (the content may need more) */
        height = w->aheadSize.cy;
        w->backReady = _cr_window_paint_back(w);
    }
    SIZE outer = _cr_outer_size(w, width, height);
    SetWindowPos(w->hwnd, NULL, w->place.x, w->place.y, outer.cx, outer.cy,
                 (w->movesToPlace ? 0 : SWP_NOMOVE) | SWP_NOZORDER | SWP_NOACTIVATE);
    w->movesToPlace = NO;
    /* (no WM_SIZE came: something keeps the window at the size it had) */
    if (w->ahead && !_cr_window_show_ahead(w)) _cr_win32_window_schedule_layout(w);
}

/* The window has got the size which its views were laid out for; NO: it has another one, or nothing was done for it */
static BOOL _cr_window_show_ahead(_CRWin32Window *w) {
    if (!w->ahead) return NO;
    w->ahead = NO;
    RECT client;
    GetClientRect(w->hwnd, &client);
    if (client.right != w->aheadSize.cx || client.bottom != w->aheadSize.cy) {
        w->backReady = NO;
        return NO;
    }
    /* (the system knew nothing of the new size when these were painted) */
    for (int i = 0; w->backReady && i < w->paintedPlaces.count; i++) {
        InvalidateRect(w->hwnd, &w->paintedPlaces.rects[i], FALSE);
    }
    _cr_window_show_layout(w, NO);
    return YES;
}

/* The client area, in pixels: the one which the window gets next while its views are laid out for that */
static void _cr_client_rect(_CRWin32Window *w, RECT *client) {
    GetClientRect(w->hwnd, client);
    if (w->ahead) SetRect(client, 0, 0, w->aheadSize.cx, w->aheadSize.cy);
}

/* The size for a new content (_crb_window_fit). NO: the window has it. */
static BOOL _cr_window_fit(_CRWin32Window *w) {
    if (!w->fitsLater || w->inLayout) return NO;
    w->fitsLater = NO;
    if (!IsWindowVisible(w->hwnd) || IsIconic(w->hwnd) || IsZoomed(w->hwnd) || w->fullScreen) return NO;
    BOOL kept = _cr_win32_keep_sizes(YES);
    if (!kept) _cr_win32_sizes_changed();
    int minW, minH, width = w->fitWidth, height = w->fitHeight;
    _cr_content_minimum(w, width, &minW, &minH);
    RECT client;
    GetClientRect(w->hwnd, &client);
    int pixelsWide = _cr_pixels(w, MAX(width, minW)), pixelsHigh = _cr_pixels(w, MAX(height, minH));
    BOOL other = pixelsWide != client.right || pixelsHigh != client.bottom;
    if (other) _cr_window_resize(w, pixelsWide, pixelsHigh);
    _cr_win32_keep_sizes(kept);
    return other;
}

void _cr_win32_window_schedule_layout(_CRWin32Window *w) {
    if (!w->hwnd) return;
    if (w->inLayout) {
        w->layoutAgain = YES;
        return;
    }
    w->layoutWhole = YES;
    if (!w->layoutPosted) w->layoutPosted = PostMessageW(w->hwnd, CR_WM_LAYOUT, 0, 0) != 0;
}

void _cr_win32_window_schedule_part(_CRWin32Window *w, _CRWin32View *v) {
    if (!w->hwnd) return;
    if (!w->layoutParts) w->layoutParts = [NSMutableArray array];
    if (![w->layoutParts containsObject:v]) [w->layoutParts addObject:v];
    if (w->inLayout || w->layoutPosted) return; /* (the layout which goes on comes to it at its end) */
    w->layoutPosted = PostMessageW(w->hwnd, CR_WM_LAYOUT, 0, 0) != 0;
}

void _cr_win32_window_layout_if_needed(_CRWin32Window *w) {
    if (!w->layoutPosted) return;
    w->layoutPosted = NO;
    if (_cr_window_fit(w)) return;
    _cr_window_layout(w, w->layoutWhole);
}

/* Paints what a rectangle of the back buffer shows. All that is there is painted, from the back to the front, and nothing
   outside: the clip is on whole pixels, so its edge leaves no trace. */
static void _cr_window_paint_place(_CRWin32Window *w, CGContextRef context, const RECT *place) {
    double scale = _cr_win32_window_scale(w);
    int width = (int)CGImageGetWidth(w->back), height = (int)CGImageGetHeight(w->back);
    CGContextSaveGState(context);
    if (place->right - place->left < width || place->bottom - place->top < height) {
        CGContextClipToRect(context, CGRectMake(place->left, place->top, place->right - place->left,
                                                place->bottom - place->top));
    }
    CGContextScaleCTM(context, scale, scale);
    if (!w->layered) {
        CRThemeRGB background = _crb_theme()->windowBackground;
        CGContextSetRGBFillColor(context, background.r, background.g, background.b, 1.0);
        CGContextFillRect(context, CGRectMake(0, 0, width / scale, height / scale));
    }
    _cr_win32_view_paint(w->root, context, NSMakeRect(place->left / scale, place->top / scale,
                                                      (place->right - place->left) / scale,
                                                      (place->bottom - place->top) / scale));
    if (w->backLine >= 0) {
        CRThemeRGB fg = _crb_theme()->windowForeground;
        CGContextSetRGBFillColor(context, fg.r, fg.g, fg.b, 0.15);
        CGContextFillRect(context, CGRectMake(0, w->backLine, width / scale, 1));
    }
    if (w->layered) _cr_win32_native_paint_picture(w->root, context); /* (the system does not show its child windows) */
    CGContextRestoreGState(context);
}

/* Paints what of the back buffer is not right any more (CRPaint.m); the child windows are not touched. NO: there is no
   back buffer. */
static BOOL _cr_window_paint_back(_CRWin32Window *w) {
    RECT client;
    _cr_client_rect(w, &client);
    if (client.right <= 0 || client.bottom <= 0) return NO;
    if (!w->back || CGImageGetWidth(w->back) != (size_t)client.right ||
        CGImageGetHeight(w->back) != (size_t)client.bottom) {
        if (w->back) CGImageRelease(w->back);
        /* opaque (the window paints its background first): text can be smoothed with ClearType */
        CGImageRef back = w->layered ? _cr_image_create((size_t)client.right, (size_t)client.bottom)
                                     : _cr_image_create_opaque((size_t)client.right, (size_t)client.bottom);
        w->back = back;
        w->allDirty = YES;
    } else if (w->layered) {
        size_t stride;
        unsigned char *pixels = _cr_image_pixels(w->back, &stride);
        if (pixels) memset(pixels, 0, stride * (size_t)client.bottom);
        w->allDirty = YES;
    }
    double scale = _cr_win32_window_scale(w);
    int line = w->toolbar && w->toolbar->visible ? w->toolbar->y + w->toolbar->height - 1 : -1;
    if (scale != w->backScale || line != w->backLine) w->allDirty = YES;
    _cr_win32_window_follow(w);
    if (w->allDirty) {
        w->paintedPlaces.count = 1;
        w->paintedPlaces.rects[0] = client;
    } else {
        w->paintedPlaces = w->dirty;
        for (int i = 0; i < w->late.count; i++) _cr_win32_places_add(&w->paintedPlaces, w->late.rects[i]);
        if (!w->paintedPlaces.count) return YES;
    }
    CGContextRef context = w->back ? _crb_image_context(w->back) : NULL;
    if (!context) {
        w->allDirty = YES;
        return NO;
    }
    w->backScale = scale;
    w->backLine = line;
    w->allDirty = NO;
    w->dirty.count = w->late.count = 0; /* (from here on they get what the painting itself changes) */
    if (!w->layered) {
        /* What is painted here has to reach the screen, and WM_PAINT copies only what the system was asked for: that
           knows nothing yet of the late places, and of a window which is painted whole for a small change. (Before the
           painting, and before BeginPaint, which takes it all: this asks for no other paint after that.) */
        for (int i = 0; i < w->paintedPlaces.count; i++) InvalidateRect(w->hwnd, &w->paintedPlaces.rects[i], FALSE);
    }
    w->painting = YES;
    w->paintContext = context;
    for (int i = 0; i < w->paintedPlaces.count; i++) {
        const RECT *place = &w->paintedPlaces.rects[i];
        w->paintedPlace = *place;
        _cr_window_paint_place(w, context, place);
        w->paintedPixels += (uint64_t)(place->right - place->left) * (uint64_t)(place->bottom - place->top);
        _cr_win32_places_add(&w->behindControls, *place);
    }
    w->paintContext = NULL;
    CGContextRelease(context);
    w->painting = NO;
    return YES;
}

BOOL _cr_win32_popup_paint(_CRWin32Window *w) {
    if (!w->hwnd) return NO;
    _cr_win32_window_layout_if_needed(w);
    if (!_cr_window_paint_back(w)) return NO;
    if (!w->layered) _cr_win32_native_refresh(w);
    return YES;
}

static CGImageRef _cr_window_paint(_CRWin32Window *w) {
    if (!w->hwnd) return NULL;
    if (w->backReady) return w->back;
    _cr_win32_window_layout_if_needed(w);
    if (!_cr_window_paint_back(w)) return NULL;
    _cr_win32_native_refresh(w);
    return w->back;
}

/* The background of the window where the back buffer does not reach: the window has grown, and is painted only after its
   layout. The system fills nothing by itself, and shows black where nothing was painted. */
static void _cr_window_fill_uncovered(_CRWin32Window *w, HDC dc) {
    int saved = SaveDC(dc);
    if (w->back) ExcludeClipRect(dc, 0, 0, (int)CGImageGetWidth(w->back), (int)CGImageGetHeight(w->back));
    RECT rest;
    if (GetClipBox(dc, &rest) > NULLREGION) {
        CRThemeRGB c = _crb_theme()->windowBackground;
        HBRUSH brush = CreateSolidBrush(RGB((int)(c.r * 255 + 0.5), (int)(c.g * 255 + 0.5), (int)(c.b * 255 + 0.5)));
        FillRect(dc, &rest, brush);
        DeleteObject(brush);
    }
    RestoreDC(dc, saved);
}

/* The back buffer into another DC: a native control asks its parent for what is behind it */
static void _cr_window_copy_back(_CRWin32Window *w, HDC dc) {
    _cr_window_fill_uncovered(w, dc);
    if (!w->back) return;
    size_t stride;
    _cr_image_pixels(w->back, &stride); /* what was drawn has arrived in the bitmap */
    HDC memory = CreateCompatibleDC(dc);
    HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(w->back));
    BitBlt(dc, 0, 0, (int)CGImageGetWidth(w->back), (int)CGImageGetHeight(w->back), memory, 0, 0, SRCCOPY);
    SelectObject(memory, old);
    DeleteDC(memory);
}

CGImageRef _cr_win32_window_render_changes(NSWindow *window) {
    _CRWin32Window *w = _cr_win32_window_peer(window);
    CGImageRef image = w ? _cr_window_paint(w) : NULL;
    _cr_image_fix_alpha(image);
    return image;
}

CGImageRef _cr_win32_window_render(NSWindow *window) {
    _CRWin32Window *w = _cr_win32_window_peer(window);
    if (w) w->allDirty = YES;
    return _cr_win32_window_render_changes(window);
}

/* WM_PAINT: paints what has changed, and copies to the screen what the system asks for (that, and what was uncovered) */
static void _cr_window_blit(_CRWin32Window *w) {
    CGImageRef image = _cr_window_paint(w);
    PAINTSTRUCT paint;
    HDC dc = BeginPaint(w->hwnd, &paint);
    RECT all = { 0, 0, image ? (LONG)CGImageGetWidth(image) : 0, image ? (LONG)CGImageGetHeight(image) : 0 }, part;
    if (IntersectRect(&part, &all, &paint.rcPaint)) {
        size_t stride;
        _cr_image_pixels(image, &stride); /* what was drawn has arrived in the bitmap */
        HDC memory = CreateCompatibleDC(dc);
        HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(image));
        BitBlt(dc, part.left, part.top, part.right - part.left, part.bottom - part.top, memory, part.left, part.top,
               SRCCOPY);
        SelectObject(memory, old);
        DeleteDC(memory);
    }
    EndPaint(w->hwnd, &paint);
    /* what has changed while the window was painted: the system takes that for painted */
    if (image && w->allDirty) InvalidateRect(w->hwnd, NULL, FALSE);
    for (int i = 0; image && i < w->dirty.count; i++) InvalidateRect(w->hwnd, &w->dirty.rects[i], FALSE);
}

/* --- Focus and cursor --- */

void _cr_win32_window_set_focus(_CRWin32Window *w, _CRWin32View *v) {
    if (w->focus == v) {
        /* a control chosen before it was in the window could not take the keyboard then */
        /* (a combo box has the focus in the edit which is a part of it) */
        if (v && v->hwnd && w->active && GetFocus() != v->hwnd && !IsChild(v->hwnd, GetFocus()) &&
            IsChild(w->hwnd, v->hwnd)) {
            SetFocus(v->hwnd);
        }
        return;
    }
    w->focus = v;
    if (v && v->hwnd) {
        if (w->active) SetFocus(v->hwnd);
    } else if (w->hwnd && IsChild(w->hwnd, GetFocus())) {
        SetFocus(w->hwnd);
    }
    NSWindow *window = _cr_nswindow(w);
    if (window && !_CRWindowIsChangingFirstResponder(window)) {
        _CRWindowFocusChanged(window, (__bridge CRViewPeer)v);
    }
    _cr_win32_window_invalidate(w);
}

/* The system cursor which stands for a CSS cursor name */
static HCURSOR _cr_cursor_of_name(NSString *name) {
    static const struct {
        const char *name;
        int id;
    } cursors[] = {
        { "text", 32513 },        { "vertical-text", 32513 }, { "crosshair", 32515 },  { "pointer", 32649 },
        { "grab", 32646 },        { "grabbing", 32646 },      { "w-resize", 32644 },   { "e-resize", 32644 },
        { "ew-resize", 32644 },   { "col-resize", 32644 },    { "n-resize", 32645 },   { "s-resize", 32645 },
        { "ns-resize", 32645 },   { "row-resize", 32645 },    { "no-drop", 32648 },    { "not-allowed", 32648 },
    };
    const char *s = name.UTF8String;
    if (s && strcmp(s, "none") == 0) return NULL;
    int id = 32512; /* IDC_ARROW */
    for (size_t i = 0; s && i < sizeof(cursors) / sizeof(cursors[0]); i++) {
        if (strcmp(s, cursors[i].name) == 0) id = cursors[i].id;
    }
    return LoadCursorW(NULL, MAKEINTRESOURCEW(id));
}

void _cr_win32_window_set_cursor(_CRWin32Window *w, NSString *name) {
    g_cursorWindow = w;
    w->cursorName = name;
    w->cursor = _cr_cursor_of_name(name);
    POINT p;
    if (w->hwnd && GetCursorPos(&p) && WindowFromPoint(p) == w->hwnd) SetCursor(w->cursor);
}

void _crb_cursor_apply(const char *name) {
    _CRWin32Window *w = g_cursorWindow;
    if (w) _cr_win32_window_set_cursor(w, name ? [NSString stringWithUTF8String:name] : nil);
}

/* --- Messages --- */

static void _cr_window_dark_title(_CRWin32Window *w) {
    WINBOOL dark = _crb_theme()->dark;
    w->titleDark = dark != 0;
    DwmSetWindowAttribute(w->hwnd, CR_DWM_DARK_MODE, &dark, sizeof(dark));
}

/* Windows 10 draws the title bar in its new look only when the window is activated or not any more: it is told so, and
   then what it is */
static void _cr_window_redraw_title(_CRWin32Window *w) {
    if (!IsWindowVisible(w->hwnd) || GetWindowLongPtrW(w->hwnd, GWL_STYLE) & WS_POPUP) return;
    DefWindowProcW(w->hwnd, WM_NCACTIVATE, !w->active, 0);
    DefWindowProcW(w->hwnd, WM_NCACTIVATE, w->active, 0);
}

/* Once the theme is loaded again. Not from the message which says that the system's settings have changed: the theme is
   still the one before then (_cr_win32_theme_changed_soon). */
void _cr_win32_windows_theme_changed(void) {
    _cr_win32_layouts_changed();
    for (NSWindow *window in _CRAllWindows()) {
        _CRWin32Window *w = _cr_win32_window_peer(window);
        if (!w || !w->hwnd) continue;
        BOOL was = w->titleDark;
        _cr_window_dark_title(w);
        if (w->titleDark != was) _cr_window_redraw_title(w);
        _cr_win32_give_dark_look(w->tipControl, &w->tipDark);
        if (w->root) _cr_win32_native_theme_changed(w->root);
        _cr_win32_window_invalidate(w);
    }
    _cr_win32_about_theme_changed();
    _cr_win32_find_theme_changed();
}

/* The user drags an edge or a corner: the delegate may choose another size, which the window grows or shrinks to at the
   dragged side. NO if the size stays as it is. */
static BOOL _cr_window_sizing(_CRWin32Window *w, NSWindow *window, WPARAM edge, RECT *outer) {
    RECT now, client;
    GetWindowRect(w->hwnd, &now);
    GetClientRect(w->hwnd, &client);
    int aroundX = (now.right - now.left) - client.right, aroundY = (now.bottom - now.top) - client.bottom;
    NSSize size = NSMakeSize(_cr_points(w, outer->right - outer->left - aroundX),
                             _cr_points(w, outer->bottom - outer->top - aroundY));
    NSSize wanted = _CRWindowWillResize(window, size);
    if (NSEqualSizes(size, wanted) || wanted.width <= 0 || wanted.height <= 0) return NO;
    int width = _cr_pixels(w, (int)wanted.width) + aroundX, height = _cr_pixels(w, (int)wanted.height) + aroundY;
    if (edge == WMSZ_LEFT || edge == WMSZ_TOPLEFT || edge == WMSZ_BOTTOMLEFT) outer->left = outer->right - width;
    else outer->right = outer->left + width;
    if (edge == WMSZ_TOP || edge == WMSZ_TOPLEFT || edge == WMSZ_TOPRIGHT) outer->top = outer->bottom - height;
    else outer->bottom = outer->top + height;
    return YES;
}

static LRESULT _cr_window_proc_impl(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam);

/* A message which comes from a loop of the system (a menu, the sizing of a window) is not inside the pool of the
   application's loop: what its handling autoreleases is released when it is handled */
static LRESULT CALLBACK _cr_window_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    @autoreleasepool {
        return _cr_window_proc_impl(hwnd, message, wparam, lparam);
    }
}

/* What is different for a popup. YES: handled. */
static BOOL _cr_popup_window_message(_CRWin32Window *w, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result) {
    *result = 0;
    switch (message) {
        case WM_MOUSEACTIVATE:
            *result = MA_NOACTIVATE;
            return YES;
        case WM_NCHITTEST:
            *result = _cr_win32_popup_has_mouse_at(w, lparam) ? HTCLIENT : HTTRANSPARENT;
            return YES;
        case CR_WM_RENDER:
            w->renderPosted = NO;
            _cr_win32_popup_render(w);
            return YES;
        case WM_WINDOWPOSCHANGED: /* (its views are not told that it is shown or hidden; WM_SIZE comes from here) */
            *result = DefWindowProcW(w->hwnd, message, wparam, lparam);
            return YES;
        case WM_GETMINMAXINFO: /* it is as large as it is asked to be */
        case WM_DPICHANGED:    /* its scale is known before it goes to another monitor */
            return YES;
        case WM_PAINT:
            if (!w->layered) return NO;
            ValidateRect(w->hwnd, NULL);
            return YES;
        case WM_ERASEBKGND:
            if (!w->layered || _cr_win32_control_message(w, message, wparam, lparam, result)) return NO;
            *result = 1;
            return YES;
        case WM_COMMAND:
            if (w->layered && lparam) _cr_win32_window_invalidate(w); /* (a text field in it has changed) */
            return NO;
        default:
            return NO;
    }
}

static LRESULT _cr_window_proc_impl(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == WM_NCCREATE) {
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)((CREATESTRUCTW *)lparam)->lpCreateParams);
    }
    _CRWin32Window *w = (__bridge _CRWin32Window *)(void *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (!w) return DefWindowProcW(hwnd, message, wparam, lparam);
    NSWindow *window = _cr_nswindow(w);
    LRESULT popupResult = 0;
    if (_cr_win32_popup_message(hwnd, message, wparam, lparam, &popupResult)) return popupResult;
    if (w->popup && w->hwnd && _cr_popup_window_message(w, message, wparam, lparam, &popupResult)) return popupResult;
    /* a window blocked by a modal session is disabled, so the system gives it no input; a message which was posted to
       it arrives nevertheless, and so may a WM_CLOSE from the taskbar */
    if (w->modalBlocked) {
        BOOL press = message == WM_LBUTTONDOWN || message == WM_RBUTTONDOWN || message == WM_MBUTTONDOWN ||
                     message == WM_LBUTTONDBLCLK || message == WM_RBUTTONDBLCLK || message == WM_MBUTTONDBLCLK;
        if (message == WM_CLOSE || press || message == WM_MOUSEWHEEL || message == WM_MOUSEHWHEEL ||
            message == WM_KEYDOWN || message == WM_SYSKEYDOWN || message == WM_CHAR ||
            (message == WM_COMMAND && !lparam)) {
            return 0;
        }
        /* a click on it brings the session's window forward */
        if (message == WM_SETCURSOR && LOWORD(lparam) == (WORD)HTERROR &&
            (HIWORD(lparam) == WM_LBUTTONDOWN || HIWORD(lparam) == WM_RBUTTONDOWN)) {
            NSWindow *modal = _CRModalWindow();
            HWND front = modal ? _cr_win32_window_hwnd(modal) : NULL;
            if (front) SetForegroundWindow(front);
        }
    }
    switch (message) {
        case WM_CLOSE:
            [window performClose:nil];
            return 0;
        case WM_DESTROY:
            _cr_win32_menu_window_destroyed(w);
            if (!w->destroying) _cr_win32_popup_window_goes(w);
            if (!w->destroying) {
                /* destroyed by the system (with its owner): the peer is gone */
                _cr_win32_drag_revoke(hwnd);
                _cr_win32_view_park_native(w->root);
                _cr_win32_native_park_leaving(w);
                SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
                w->hwnd = NULL;
                w->tipControl = NULL; /* (destroyed with the window) */
                w->root->window = nil;
                w->nsWindow = NULL;
                (void)CFBridgingRelease((__bridge void *)w); /* the reference of the peer */
                if (window) _CRWindowPeerDestroyed(window);
            }
            return 0;
        case WM_ACTIVATE:
            w->active = LOWORD(wparam) != WA_INACTIVE;
            /* (the owner of the menu of a status item is none of the program's windows) */
            if (window && [window _crIsListed]) _CRWindowKeyStateChanged(window, w->active);
            /* a toolbar's buttons look different in a window which is not active */
            for (_CRWin32View *item in w->toolbar ? w->toolbar->children : nil) {
                if ([item isKindOfClass:[_CRWin32Control class]]) _cr_win32_native_redraw((_CRWin32Control *)item);
            }
            _cr_win32_window_invalidate(w); /* (and so may anything in the views) */
            break;
        case WM_SHOWWINDOW:
            if (wparam && !w->popup) _cr_win32_window_invalidate(w);
            break;
        case WM_SIZE:
            if (wparam != SIZE_MINIMIZED && w->root) {
                if (w->inLayout) {
                    w->layoutAgain = YES;
                } else if (!_cr_window_show_ahead(w)) {
                    w->fitsLater = NO;
                    w->layoutPosted = NO;
                    _cr_window_layout(w, YES);
                }
                if (window && w->hwnd && IsWindowVisible(hwnd) && !IsZoomed(hwnd) && !IsIconic(hwnd) &&
                    !w->fullScreen) {
                    int width, height;
                    _crb_window_size((__bridge CRWindowPeer)w, &width, &height);
                    _CRWindowResized(window, width, height);
                }
                if (window && w->hwnd) _CRWindowFrameSizeChanged(window);
            }
            break;
        case WM_WINDOWPOSCHANGED: {
            /* shown, hidden, minimized or restored, by the program or the system (after the fact, unlike
               WM_SHOWWINDOW); DefWindowProc sends WM_SIZE from here */
            LRESULT result = DefWindowProcW(hwnd, message, wparam, lparam);
            if (window && w->hwnd) _CRWindowShowStateChanged(window, IsIconic(hwnd) != 0);
            return result;
        }
        case WM_SIZING:
            if (window && w->hwnd && _cr_window_sizing(w, window, wparam, (RECT *)lparam)) return TRUE;
            break;
        case WM_GETMINMAXINFO: {
            MINMAXINFO *info = (MINMAXINFO *)lparam;
            int minW = 0, minH = 0;
            RECT now = { 0, 0, 0, 0 };
            if (w->hwnd) GetClientRect(w->hwnd, &now);
            if (w->root) _cr_content_minimum(w, _cr_points(w, now.right), &minW, &minH);
            if (w->minWidth > minW) minW = w->minWidth;
            if (w->minHeight > minH) minH = w->minHeight;
            /* as on GTK, the menu bar keeps to one line */
            int bar = w->hwnd ? _cr_menu_bar_width(hwnd) : 0;
            if ((minW > 0 || minH > 0 || bar > 0) && w->hwnd) {
                int across = _cr_pixels(w, minW);
                SIZE outer = _cr_outer_size(w, bar > across ? bar : across, _cr_pixels(w, minH));
                if (minW > 0 || bar > 0) info->ptMinTrackSize.x = outer.cx;
                if (minH > 0) info->ptMinTrackSize.y = outer.cy;
            }
            /* (not in full screen, which has no borders to drag) */
            if ((w->maxWidth > 0 || w->maxHeight > 0) && w->hwnd && !w->fullScreen) {
                SIZE outer = _cr_outer_size(w, _cr_pixels(w, w->maxWidth), _cr_pixels(w, w->maxHeight));
                if (w->maxWidth > 0) info->ptMaxTrackSize.x = MAX(outer.cx, info->ptMinTrackSize.x);
                if (w->maxHeight > 0) info->ptMaxTrackSize.y = MAX(outer.cy, info->ptMinTrackSize.y);
            }
            return 0;
        }
        case WM_SYSCOMMAND:
            /* the button to maximize, a double click on the title bar: up to the largest size, where the window is */
            if ((wparam & 0xFFF0) == SC_MAXIMIZE && [window _zoomIsLimited:NULL]) {
                [window zoom:nil];
                return 0;
            }
            /* Alt or F10 alone, Alt with a letter: the menu bar is a view, which has had the keys. (The system would go
               into the window's own menu, which is for Alt+Space.) */
            if ((wparam & 0xFFF0) == SC_KEYMENU && w->menuView && lparam != ' ') return 0;
            /* the same for a native bar which is hidden, or shown for a moment */
            if ((wparam & 0xFFF0) == SC_KEYMENU && w->menuBar && !_CRMenuBarVisible() && lparam != ' ') return 0;
            break;
        case CR_WM_ENTER_MENU:
            if (w->menuBar && !w->menuHidden) DefWindowProcW(hwnd, WM_SYSCOMMAND, SC_KEYMENU, 0); /* (until it is left) */
            w->entersMenu = NO;
            _CRMenuBarWasLeft();
            return 0;
        case WM_NCLBUTTONDOWN:
        case WM_NCRBUTTONDOWN:
        case WM_NCMBUTTONDOWN:
        case WM_MOVE:
            _CRMenuBarForgetAlt();
            break;
        case WM_DPICHANGED: {
            const RECT *r = (const RECT *)lparam;
            SetWindowPos(hwnd, NULL, r->left, r->top, r->right - r->left, r->bottom - r->top,
                         SWP_NOZORDER | SWP_NOACTIVATE);
            [window _backingScaleMayHaveChanged];
            _cr_win32_window_schedule_layout(w);
            _cr_win32_window_invalidate(w);
            return 0;
        }
        case WM_ERASEBKGND:
            if (_cr_win32_control_message(w, message, wparam, lparam, &(LRESULT){ 0 })) return 1;
            /* The window's own DC: what was uncovered (a control moved or went away, the window has grown) would be black
               until WM_PAINT, which comes after the layout. The last picture is good enough until then. Or a DC of
               another window: a native control paints its background with its parent's. */
            _cr_window_copy_back(w, (HDC)wparam);
            return 1;
        case WM_PRINTCLIENT:
            if (_cr_win32_control_message(w, message, wparam, lparam, &(LRESULT){ 0 })) return 0;
            _cr_window_copy_back(w, (HDC)wparam);
            return 0;
        case WM_SETFOCUS:
            /* the keyboard goes back to the native control which had it */
            if (w->focus && w->focus->hwnd && IsChild(hwnd, w->focus->hwnd)) SetFocus(w->focus->hwnd);
            break;
        case WM_INITMENUPOPUP:
            if (!HIWORD(lparam)) _cr_win32_menu_will_open(w, (HMENU)wparam); /* (not the system's menu) */
            break;
        case WM_UNINITMENUPOPUP:
            if (!(HIWORD(lparam) & MF_SYSMENU)) _cr_win32_menu_did_close((HMENU)wparam);
            break;
        case WM_COMMAND:
            /* from a menu: no control, and not an accelerator */
            if (!lparam && !HIWORD(wparam) && _cr_win32_menu_command(w, LOWORD(wparam))) return 0;
            /* fall through */
        case WM_HSCROLL:
        case WM_VSCROLL:
        case WM_DRAWITEM:
        case WM_NOTIFY:
        case WM_CTLCOLOREDIT:
        case WM_CTLCOLORLISTBOX:
        case WM_CTLCOLORSTATIC:
        case WM_CTLCOLORBTN: {
            LRESULT result = 0;
            if (_cr_win32_control_message(w, message, wparam, lparam, &result)) return result;
            break;
        }
        case WM_PAINT:
            _cr_window_blit(w);
            return 0;
        case CR_WM_LAYOUT:
            _cr_win32_window_layout_if_needed(w);
            return 0;
        case WM_SETTINGCHANGE:
        case WM_SYSCOLORCHANGE:
        case WM_THEMECHANGED:
        case WM_DWMCOLORIZATIONCOLORCHANGED:
            _cr_win32_text_smoothing_changed(); /* (font smoothing is one of the settings) */
            _cr_win32_theme_changed_soon();
            break;
        case WM_QUERYENDSESSION:
            return _cr_win32_session_may_end(hwnd, ((DWORD)lparam & ENDSESSION_CRITICAL) != 0);
        case WM_ENDSESSION:
            if (wparam) _cr_win32_session_ends();
            else _cr_win32_session_recheck_refusal(); /* (the end was cancelled, the program goes on) */
            return 0;
        case WM_SETCURSOR:
            if ((HWND)wparam == hwnd && LOWORD(lparam) == HTCLIENT) {
                SetCursor(w->cursor);
                return TRUE;
            }
            break;
        default: {
            LRESULT result = 0;
            if (_cr_win32_input(w, message, wparam, lparam, &result)) return result;
            break;
        }
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
}

/* --- Life --- */

CRWindowPeer _crb_window_create(void *window, NSSize contentSize, BOOL resizable) {
    static ATOM atom;
    if (!atom) {
        WNDCLASSEXW cls = { 0 };
        cls.cbSize = sizeof(cls);
        cls.lpfnWndProc = _cr_window_proc;
        cls.hInstance = GetModuleHandleW(NULL);
        cls.lpszClassName = CR_WINDOW_CLASS;
        cls.hIcon = LoadIconW(NULL, MAKEINTRESOURCEW(32512)); /* IDI_APPLICATION */
        atom = RegisterClassExW(&cls);
        if (!atom) return NULL;
        /* that of popovers: with a shadow */
        cls.lpszClassName = CR_POPOVER_CLASS;
        cls.style = CS_DROPSHADOW;
        if (!RegisterClassExW(&cls)) return NULL;
    }
    _CRWin32Window *w = [[_CRWin32Window alloc] init];
    w->nsWindow = window;
    w->cursor = _cr_cursor_of_name(nil);
    DWORD style = WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN;
    if (!resizable) style &= ~(DWORD)(WS_THICKFRAME | WS_MAXIMIZEBOX);
    BOOL popover = _cr_win32_is_popover_window((__bridge NSWindow *)window); /* no frame, not in the task bar */
    if (popover) style = WS_POPUP | WS_CLIPCHILDREN;
    CRWindowPeer peer = (CRWindowPeer)CFBridgingRetain(w);
    /* (its messages are handled under the same activation context, and so is what is made then) */
    CR_ACTCTX_SCOPE;
    w->hwnd = CreateWindowExW(popover ? WS_EX_TOOLWINDOW : 0, popover ? CR_POPOVER_CLASS : CR_WINDOW_CLASS, L"", style,
                              CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT, NULL, NULL,
                              GetModuleHandleW(NULL), (__bridge void *)w);
    if (!w->hwnd) {
        (void)CFBridgingRelease(peer);
        return NULL;
    }
    w->root = (_CRWin32View *)CFBridgingRelease(_cr_win32_view_new());
    w->root->window = w;
    _cr_window_dark_title(w);
    _cr_win32_drag_register(w->hwnd);
    if (!popover) _crb_window_set_icon(peer, NULL); /* the program's own, until the application sets one */
    _crb_window_set_size(peer, (int)contentSize.width, (int)contentSize.height);
    return peer;
}

CRWindowPeer _cr_win32_popup_peer_create(void *window, NSSize size, BOOL layered, id popup) {
    static ATOM atom;
    if (!atom) {
        WNDCLASSEXW cls = { 0 };
        cls.cbSize = sizeof(cls);
        cls.lpfnWndProc = _cr_window_proc;
        cls.hInstance = GetModuleHandleW(NULL);
        cls.lpszClassName = CR_POPUP_CLASS;
        atom = RegisterClassExW(&cls);
        if (!atom) return NULL;
    }
    _CRWin32Window *w = [[_CRWin32Window alloc] init];
    w->nsWindow = window;
    w->popup = popup;
    w->layered = layered;
    w->cursor = _cr_cursor_of_name(nil);
    CRWindowPeer peer = (CRWindowPeer)CFBridgingRetain(w);
    CR_ACTCTX_SCOPE;
    /* never the active window (but the owner of a menu), in no task bar, over the windows of other programs as the system's
       menus are */
    w->hwnd = CreateWindowExW((popup ? WS_EX_NOACTIVATE : 0) | WS_EX_TOOLWINDOW | WS_EX_TOPMOST | (layered ? WS_EX_LAYERED : 0),
                              CR_POPUP_CLASS, L"", WS_POPUP | WS_CLIPCHILDREN, 0, 0, 1, 1, NULL, NULL,
                              GetModuleHandleW(NULL), (__bridge void *)w);
    if (!w->hwnd) {
        (void)CFBridgingRelease(peer);
        return NULL;
    }
    w->root = (_CRWin32View *)CFBridgingRelease(_cr_win32_view_new());
    w->root->window = w;
    _crb_window_set_size(peer, (int)size.width, (int)size.height);
    return peer;
}

void _cr_win32_popup_set_scale(_CRWin32Window *w, double scale) {
    double before = _cr_win32_window_scale(w);
    w->fixedScale = scale;
    if (before == scale) return;
    [_cr_nswindow(w) _backingScaleMayHaveChanged];
    _cr_win32_window_schedule_layout(w);
}

/* The buttons go with the system menu, all of them; the close button alone can only be disabled */
void _crb_window_set_closable(CRWindowPeer peer, BOOL closable, BOOL otherButtons) {
    HWND hwnd = _cr_peer(peer)->hwnd;
    if (!hwnd) return;
    LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
    if (style & WS_POPUP) return; /* it has no title bar */
    LONG_PTR wanted = closable || otherButtons ? style | WS_SYSMENU : style & ~(LONG_PTR)WS_SYSMENU;
    if (wanted != style) {
        SetWindowLongPtrW(hwnd, GWL_STYLE, wanted);
        SetWindowPos(hwnd, NULL, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    }
    HMENU menu = wanted & WS_SYSMENU ? GetSystemMenu(hwnd, FALSE) : NULL;
    if (menu) EnableMenuItem(menu, SC_CLOSE, MF_BYCOMMAND | (closable ? MF_ENABLED : MF_GRAYED));
}

/* A window with an owner is not in the task bar and cannot be minimized by itself */
void _crb_window_set_owner(CRWindowPeer peer, CRWindowPeer ownerPeer) {
    _CRWin32Window *w = _cr_peer(peer);
    HWND owner = ownerPeer ? _cr_peer(ownerPeer)->hwnd : NULL;
    if (!w->hwnd) return;
    w->outlivesOwner = owner != NULL;
    SetWindowLongPtrW(w->hwnd, GWLP_HWNDPARENT, (LONG_PTR)owner);
    LONG_PTR style = GetWindowLongPtrW(w->hwnd, GWL_STYLE);
    SetWindowLongPtrW(w->hwnd, GWL_STYLE, owner ? style & ~(LONG_PTR)WS_MINIMIZEBOX : style | WS_MINIMIZEBOX);
}

/* The system destroys the windows which a window owns along with it: not those which are to outlive it */
static void _cr_window_free_owned(HWND owner) {
    for (NSWindow *other in _CRAllWindows()) {
        _CRWin32Window *o = [other _windowPeer] ? _cr_peer([other _windowPeer]) : nil;
        if (o && o->outlivesOwner && o->hwnd && GetWindow(o->hwnd, GW_OWNER) == owner) {
            _crb_window_set_owner((__bridge CRWindowPeer)o, NULL);
        }
    }
}

void _crb_window_destroy(CRWindowPeer peer, void *window) {
    (void)window;
    _CRWin32Window *w = (_CRWin32Window *)CFBridgingRelease(peer);
    _cr_win32_popup_window_goes(w);
    if (w->hwnd) _cr_window_free_owned(w->hwnd);
    if (w->menuView && w->menuView->parent == w->root) {
        _crb_view_remove_from_parent((__bridge CRViewPeer)w->menuView); /* (its view may outlive the window) */
    }
    w->menuView = nil;
    w->nsWindow = NULL;
    w->destroying = YES;
    _cr_win32_view_park_native(w->root); /* the controls keep their state */
    _cr_win32_native_park_leaving(w);
    w->root->window = nil;
    w->focus = nil;
    w->pressView = nil;
    w->toolbar = nil;
    if (w->hwnd) {
        HWND hwnd = w->hwnd;
        w->hwnd = NULL;
        w->tipControl = NULL; /* (destroyed with the window) */
        _cr_win32_drag_revoke(hwnd);
        DestroyWindow(hwnd);
    }
    if (w->iconBig) DestroyIcon(w->iconBig);
    if (w->iconSmall) DestroyIcon(w->iconSmall);
    w->iconBig = w->iconSmall = NULL;
}

CRViewPeer _crb_window_retain_root_peer(CRWindowPeer peer) {
    return (CRViewPeer)CFBridgingRetain(_cr_peer(peer)->root);
}

/* --- Icon --- */

/* An icon of the pixels of the image (ARGB, premultiplied), scaled to cx x cy; NULL if that fails */
HICON _cr_win32_icon_of_image(CGImageRef image, int cx, int cy) {
    unsigned char *pixels;
    size_t stride;
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    if (!width || !height || !_crb_image_lock_pixels(image, &pixels, &stride)) return NULL;
    BITMAPINFO info = { .bmiHeader = { sizeof(BITMAPINFOHEADER), (LONG)width, -(LONG)height, 1, 32, BI_RGB, 0, 0, 0, 0, 0 } };
    void *bits = NULL;
    HBITMAP color = CreateDIBSection(NULL, &info, DIB_RGB_COLORS, &bits, NULL, 0);
    HBITMAP mask = CreateBitmap((int)width, (int)height, 1, 1, NULL); /* (not used where there is alpha) */
    HICON icon = NULL;
    if (color && bits && mask) {
        for (size_t y = 0; y < height; y++) {
            memcpy((unsigned char *)bits + y * width * 4, pixels + y * stride, width * 4);
        }
        ICONINFO ii = { TRUE, 0, 0, mask, color };
        icon = CreateIconIndirect(&ii);
    }
    _crb_image_unlock_pixels(image, NO);
    if (color) DeleteObject(color);
    if (mask) DeleteObject(mask);
    if (icon && ((int)width != cx || (int)height != cy)) {
        HICON scaled = (HICON)CopyImage(icon, IMAGE_ICON, cx, cy, 0);
        if (scaled) {
            DestroyIcon(icon);
            icon = scaled;
        }
    }
    return icon;
}

HICON _cr_win32_icon_of_program(int cx, int cy) {
    WCHAR program[MAX_PATH];
    HICON icon = NULL;
    GetModuleFileNameW(NULL, program, MAX_PATH);
    if (PrivateExtractIconsW(program, 0, cx, cy, &icon, NULL, 1, 0) != 1) return NULL;
    return icon;
}

void _crb_window_set_icon(CRWindowPeer peer, CGImageRef image) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd) return;
    UINT dpi = GetDpiForWindow(w->hwnd);
    if (!dpi) dpi = 96;
    int big = GetSystemMetricsForDpi(SM_CXICON, dpi), small = GetSystemMetricsForDpi(SM_CXSMICON, dpi);
    HICON newBig = image ? _cr_win32_icon_of_image(image, big, big) : _cr_win32_icon_of_program(big, big);
    HICON newSmall = image ? _cr_win32_icon_of_image(image, small, small) : _cr_win32_icon_of_program(small, small);
    /* (the window no longer uses the old ones when WM_SETICON has returned) */
    SendMessageW(w->hwnd, WM_SETICON, ICON_BIG, (LPARAM)newBig);
    SendMessageW(w->hwnd, WM_SETICON, ICON_SMALL, (LPARAM)newSmall);
    if (w->iconBig) DestroyIcon(w->iconBig);
    if (w->iconSmall) DestroyIcon(w->iconSmall);
    w->iconBig = newBig;
    w->iconSmall = newSmall;
}

/* --- Title and size --- */

void _crb_window_set_title(CRWindowPeer peer, NSString *title) {
    WCHAR *text = _cr_win32_wstring(title ?: @"");
    SetWindowTextW(_cr_peer(peer)->hwnd, text);
    free(text);
}

void _crb_window_set_size(CRWindowPeer peer, int width, int height) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd || width <= 0 || height <= 0) return;
    if (w->popup) {
        SetWindowPos(w->hwnd, NULL, 0, 0, _cr_pixels(w, width), _cr_pixels(w, height),
                     SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
        return;
    }
    /* (the system asks for the least size, and WM_SIZE lays out, before SetWindowPos returns: all go by the same sizes) */
    BOOL kept = _cr_win32_keep_sizes(YES);
    if (!kept) _cr_win32_sizes_changed();
    int minW, minH;
    _cr_content_minimum(w, width, &minW, &minH);
    if (minW > width) width = minW;
    if (minH > height) height = minH;
    RECT before, after;
    GetClientRect(w->hwnd, &before);
    int pixelsWide = _cr_pixels(w, width), pixelsHigh = _cr_pixels(w, height);
    w->fitsLater = NO;
    if (before.right != pixelsWide || before.bottom != pixelsHigh || w->movesToPlace) {
        _cr_window_resize(w, pixelsWide, pixelsHigh);
    }
    _cr_win32_keep_sizes(kept);
    GetClientRect(w->hwnd, &after);
    if (EqualRect(&before, &after)) _cr_win32_window_schedule_layout(w); /* (else WM_SIZE has laid out) */
}

/* The room which the content needs is not made at once: the old picture would be in a window of the new size until the next
   layout, and an animation of the frame which the program begins now is to start from the size the window has */
void _crb_window_fit(CRWindowPeer peer, int width, int height) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd || width <= 0 || height <= 0 || w->popup || !IsWindowVisible(w->hwnd) || IsIconic(w->hwnd)) {
        _crb_window_set_size(peer, width, height);
        return;
    }
    w->fitsLater = YES;
    w->fitWidth = width;
    w->fitHeight = height;
    _cr_win32_window_schedule_layout(w);
}

void _crb_window_set_animated(CRWindowPeer peer, BOOL animated) {
    _CRWin32Window *w = _cr_peer(peer);
    w->animated = animated;
    w->fitsLater = NO;
    w->movesToPlace = NO;
}

/* A window which once was not opaque stays a layered one (the system keeps its picture; it is painted as before) */
void _crb_window_set_opacity(CRWindowPeer peer, CGFloat opacity) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd) return;
    BYTE alpha = (BYTE)(opacity * 255 + 0.5);
    LONG_PTR style = GetWindowLongPtrW(w->hwnd, GWL_EXSTYLE);
    if (!(style & WS_EX_LAYERED)) {
        if (alpha == 255) return;
        SetWindowLongPtrW(w->hwnd, GWL_EXSTYLE, style | WS_EX_LAYERED);
    }
    SetLayeredWindowAttributes(w->hwnd, 0, alpha, LWA_ALPHA);
}

void _crb_window_set_min_size(CRWindowPeer peer, int width, int height) {
    _CRWin32Window *w = _cr_peer(peer);
    w->minWidth = width;
    w->minHeight = height;
}

void _crb_window_set_max_size(CRWindowPeer peer, int width, int height) {
    _CRWin32Window *w = _cr_peer(peer);
    w->maxWidth = width;
    w->maxHeight = height;
}

void _crb_window_size(CRWindowPeer peer, int *width, int *height) {
    _CRWin32Window *w = _cr_peer(peer);
    RECT client = { 0, 0, 0, 0 };
    if (w->hwnd) _cr_client_rect(w, &client);
    *width = _cr_points(w, client.right);
    *height = _cr_points(w, client.bottom);
}

/* --- Show, hide, state --- */

void _crb_window_present(CRWindowPeer peer) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd) return;
    BOOL wasVisible = IsWindowVisible(w->hwnd) != 0;
    ShowWindow(w->hwnd, IsIconic(w->hwnd) ? SW_RESTORE : SW_SHOW);
    SetForegroundWindow(w->hwnd);
    SetActiveWindow(w->hwnd);
    NSWindow *window = _cr_nswindow(w);
    if (!wasVisible && window) _CRWindowDidShow(window);
}

void _crb_window_present_inactive(CRWindowPeer peer, BOOL floating) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd) return;
    BOOL wasVisible = IsWindowVisible(w->hwnd) != 0;
    ShowWindow(w->hwnd, IsIconic(w->hwnd) ? SW_SHOWNOACTIVATE : SW_SHOWNA);
    SetWindowPos(w->hwnd, floating ? HWND_TOPMOST : HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    NSWindow *window = _cr_nswindow(w);
    if (!wasVisible && window) _CRWindowDidShow(window);
}

/* A window which cannot be the key one is not activated by a click either */
void _crb_window_set_accepts_key(CRWindowPeer peer, BOOL accepts) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd) return;
    LONG_PTR style = GetWindowLongPtrW(w->hwnd, GWL_EXSTYLE);
    LONG_PTR wanted = accepts ? (style & ~(LONG_PTR)WS_EX_NOACTIVATE) : (style | WS_EX_NOACTIVATE);
    if (wanted != style) SetWindowLongPtrW(w->hwnd, GWL_EXSTYLE, wanted);
}

void _crb_window_hide(CRWindowPeer peer) {
    ShowWindow(_cr_peer(peer)->hwnd, SW_HIDE);
}

BOOL _crb_window_is_visible(CRWindowPeer peer) {
    return IsWindowVisible(_cr_peer(peer)->hwnd) != 0;
}

BOOL _crb_window_is_active(CRWindowPeer peer) {
    return _cr_peer(peer)->active;
}

BOOL _crb_window_is_fullscreen(CRWindowPeer peer) {
    return _cr_peer(peer)->fullScreen ? YES : NO;
}

void _crb_window_minimize(CRWindowPeer peer) {
    ShowWindow(_cr_peer(peer)->hwnd, SW_MINIMIZE);
}

void _crb_window_toggle_zoom(CRWindowPeer peer) {
    HWND hwnd = _cr_peer(peer)->hwnd;
    ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
}

BOOL _crb_window_is_zoomed(CRWindowPeer peer) {
    return IsZoomed(_cr_peer(peer)->hwnd) != 0;
}

void _crb_window_toggle_fullscreen(CRWindowPeer peer) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd) return;
    if (!w->fullScreen) {
        MONITORINFO monitor = { .cbSize = sizeof(monitor) };
        w->savedPlacement.length = sizeof(w->savedPlacement);
        if (!GetMonitorInfoW(MonitorFromWindow(w->hwnd, MONITOR_DEFAULTTONEAREST), &monitor) ||
            !GetWindowPlacement(w->hwnd, &w->savedPlacement)) {
            return;
        }
        w->savedStyle = GetWindowLongPtrW(w->hwnd, GWL_STYLE);
        w->fullScreen = YES;
        SetWindowLongPtrW(w->hwnd, GWL_STYLE, w->savedStyle & ~(LONG_PTR)WS_OVERLAPPEDWINDOW);
        const RECT *r = &monitor.rcMonitor;
        SetWindowPos(w->hwnd, HWND_TOP, r->left, r->top, r->right - r->left, r->bottom - r->top,
                     SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    } else {
        w->fullScreen = NO;
        SetWindowLongPtrW(w->hwnd, GWL_STYLE, w->savedStyle);
        SetWindowPlacement(w->hwnd, &w->savedPlacement);
        SetWindowPos(w->hwnd, NULL, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    }
}

/* --- Chrome: the menu bar (the system's, outside the client area, or a view in it) and the toolbar above the content --- */

/* The menu bar takes its room from the frame: the client area keeps its size */
void _crb_window_set_menu(CRWindowPeer peer, NSMenu *menu) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd) return;
    id bar = _cr_win32_menu_bar_create(menu);
    RECT before = { 0, 0, 0, 0 };
    GetClientRect(w->hwnd, &before);
    id old = w->menuBar; /* destroyed once the window has let go of it */
    w->menuBar = bar;
    SetMenu(w->hwnd, w->menuHidden ? NULL : _cr_win32_menu_handle(bar));
    (void)old;
    RECT after = { 0, 0, 0, 0 };
    GetClientRect(w->hwnd, &after);
    if (before.bottom > 0 && after.bottom != before.bottom && !IsZoomed(w->hwnd) && !IsIconic(w->hwnd) &&
        !w->fullScreen) {
        SIZE outer = _cr_outer_size(w, before.right, before.bottom);
        SetWindowPos(w->hwnd, NULL, 0, 0, outer.cx, outer.cy, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    }
}

/* A menu bar which is a view is in the client area, above the toolbar: a part of the chrome, as on GTK. The window has no
   HMENU then. */
void _crb_window_set_menu_view(CRWindowPeer peer, CRViewPeer viewPeer) {
    _CRWin32Window *w = _cr_peer(peer);
    _CRWin32View *view = _cr_win32_view(viewPeer), *old = w->menuView;
    if (view == old && (!view || view->parent == w->root)) return;
    if (old && old->parent == w->root) _crb_view_remove_from_parent((__bridge CRViewPeer)old);
    w->menuView = view;
    if (view && view->parent != w->root) {
        if (view->parent) _crb_view_remove_from_parent(viewPeer);
        view->parent = w->root;
        [w->root->children addObject:view];
    }
    if (view) _crb_view_set_visible(viewPeer, !w->menuHidden);
    _cr_win32_sizes_changed();
    _cr_win32_window_schedule_layout(w);
}

/* The window keeps its size: with the native bar the client area gets another one */
void _crb_window_set_menu_visible(CRWindowPeer peer, BOOL visible) {
    _CRWin32Window *w = _cr_peer(peer);
    if (w->menuHidden == !visible) return;
    w->menuHidden = !visible;
    if (!w->hwnd) return;
    if (w->menuBar) {
        SetMenu(w->hwnd, visible ? _cr_win32_menu_handle(w->menuBar) : NULL);
        /* the client area moves with what was painted in it, and the bar was painted over a part of that */
        RedrawWindow(w->hwnd, NULL, NULL, RDW_INVALIDATE | RDW_ERASE | RDW_FRAME | RDW_ALLCHILDREN);
    }
    if (!w->menuView) return;
    _crb_view_set_visible((__bridge CRViewPeer)w->menuView, visible);
    _cr_win32_sizes_changed();
    _cr_win32_window_schedule_layout(w);
    if (visible) _cr_win32_window_layout_if_needed(w); /* (a menu may be opened at the bar before the next picture) */
}

/* From the message loop: Windows itself sends SC_KEYMENU right after the release of Alt, which the window must not do then */
BOOL _crb_window_enter_menu(CRWindowPeer peer) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd || !w->menuBar || w->entersMenu) return NO;
    w->entersMenu = PostMessageW(w->hwnd, CR_WM_ENTER_MENU, 0, 0) != 0;
    return w->entersMenu;
}

BOOL _crb_window_is_in_menu(CRWindowPeer peer) { return _cr_peer(peer)->entersMenu; }

void _crb_window_set_toolbar_visible(CRWindowPeer peer, BOOL visible) {
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->toolbar) return;
    _crb_view_set_visible((__bridge CRViewPeer)w->toolbar, visible);
    _cr_win32_window_schedule_layout(w);
}

CGFloat _crb_window_chrome_height(CRWindowPeer peer) {
    _CRWin32Window *w = _cr_peer(peer);
    int height = 0;
    if (w->toolbar && w->toolbar->visible) {
        _crb_view_measure((__bridge CRViewPeer)w->toolbar, YES, -1, NULL, &height);
    }
    return height + _cr_menu_view_height(w);
}

CGFloat _crb_window_chrome_width(CRWindowPeer peer) {
    _CRWin32Window *w = _cr_peer(peer);
    int width = 0;
    if (w->toolbar && w->toolbar->visible) _crb_view_measure((__bridge CRViewPeer)w->toolbar, NO, -1, &width, NULL);
    return width;
}

void _crb_window_set_chrome(CRWindowPeer peer, NSMenu *menu, NSToolbar *toolbar, NSMutableArray *toolbarItems,
                            CRViewPeer content) {
    _CRWin32Window *w = _cr_peer(peer);
    _crb_window_set_menu(peer, menu);
    if (w->toolbar && w->toolbar->parent == w->root) {
        _crb_view_remove_from_parent((__bridge CRViewPeer)w->toolbar);
    }
    w->toolbar = nil;
    [toolbarItems removeAllObjects];
    NSView *bar = toolbar ? _CRToolbarCreateView(toolbar, toolbarItems) : nil;
    if (bar && [bar _peer]) {
        w->toolbar = _cr_win32_view([bar _peer]);
        w->toolbar->parent = w->root;
        [w->root->children addObject:w->toolbar];
        _crb_view_set_visible([bar _peer], toolbar.visible);
    }
    _crb_window_set_content(peer, content);
}

/* Replaces only the content: the menu bar and the toolbar stay as they are (they are not made again, so a program
   which swaps its content view, like a preferences window with its tabs, does not make them flash) */
void _crb_window_set_content(CRWindowPeer peer, CRViewPeer content) {
    _CRWin32Window *w = _cr_peer(peer);
    _CRWin32View *view = _cr_win32_view(content);
    if (w->content && w->content != view && w->content->parent == w->root) {
        _crb_view_remove_from_parent((__bridge CRViewPeer)w->content);
    }
    w->content = view;
    if (view && view->parent != w->root) {
        if (view->parent) _crb_view_remove_from_parent(content);
        view->parent = w->root;
        [w->root->children addObject:view];
    }
    _cr_win32_window_schedule_layout(w);
}

/* --- Sheets: a window owned by its parent, which is disabled meanwhile --- */

static void _cr_window_center_over(HWND window, HWND parent) {
    RECT outer, over;
    GetWindowRect(window, &outer);
    GetWindowRect(parent, &over);
    int x = over.left + ((over.right - over.left) - (outer.right - outer.left)) / 2;
    int y = over.top + ((over.bottom - over.top) - (outer.bottom - outer.top)) / 2;
    SetWindowPos(window, NULL, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

static void _cr_window_update_enabled(_CRWin32Window *w) {
    if (w->hwnd) EnableWindow(w->hwnd, !w->modalBlocked && !w->sheetBlocked);
}

void _crb_window_attach_sheet(CRWindowPeer parent, CRWindowPeer sheetPeer) {
    HWND owner = _cr_peer(parent)->hwnd, sheet = _cr_peer(sheetPeer)->hwnd;
    SetWindowLongPtrW(sheet, GWLP_HWNDPARENT, (LONG_PTR)owner);
    _cr_peer(parent)->sheetBlocked = YES;
    _cr_window_update_enabled(_cr_peer(parent));
    _cr_window_center_over(sheet, owner);
    SetWindowTextW(sheet, L""); /* sheets show no title */
}

void _crb_window_detach_sheet(CRWindowPeer sheetPeer) {
    HWND sheet = _cr_peer(sheetPeer)->hwnd;
    HWND owner = GetWindow(sheet, GW_OWNER);
    /* before the sheet goes, so that the activation returns to the parent */
    if (owner) {
        _CRWin32Window *o = (__bridge _CRWin32Window *)(void *)GetWindowLongPtrW(owner, GWLP_USERDATA);
        if (o) {
            o->sheetBlocked = NO;
            _cr_window_update_enabled(o);
        }
    }
    ShowWindow(sheet, SW_HIDE);
    SetWindowLongPtrW(sheet, GWLP_HWNDPARENT, 0);
}

void _crb_window_sheets_ended(CRWindowPeer parent) {
    _cr_peer(parent)->sheetBlocked = NO;
    _cr_window_update_enabled(_cr_peer(parent));
}

/* --- Modal sessions --- */

void _crb_window_set_modal_blocked(CRWindowPeer peer, BOOL blocked) {
    _cr_peer(peer)->modalBlocked = blocked;
    _cr_window_update_enabled(_cr_peer(peer));
}

/* --- Position on the screen --- */

/* The height of the primary monitor in pixels: the system's Y points down from its top */
static LONG _cr_primary_height(void) {
    return GetSystemMetrics(SM_CYSCREEN);
}

BOOL _crb_window_screen_origin(CRWindowPeer peer, CRViewPeer content, NSPoint *origin) {
    (void)content; /* the content reaches the bottom left of the client area */
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd) return NO;
    RECT client;
    GetClientRect(w->hwnd, &client);
    POINT p = { 0, client.bottom };
    if (!ClientToScreen(w->hwnd, &p)) return NO;
    double scale = _cr_win32_window_scale(w);
    *origin = NSMakePoint(p.x / scale, (_cr_primary_height() - p.y) / scale);
    return YES;
}

/* A popover is a window of its own, which the views in it have as theirs */
BOOL _crb_view_popover_frame(CRViewPeer view, NSRect *frame) {
    _CRWin32Window *w = _cr_win32_view_window(_cr_win32_view(view));
    RECT r;
    if (!w || !w->hwnd || !w->nsWindow || ![(__bridge NSWindow *)w->nsWindow _crAttachedParent] ||
        !IsWindowVisible(w->hwnd) || !GetWindowRect(w->hwnd, &r)) {
        return NO;
    }
    double scale = _cr_win32_window_scale(w);
    *frame = NSMakeRect(r.left / scale, (_cr_primary_height() - r.bottom) / scale, (r.right - r.left) / scale,
                        (r.bottom - r.top) / scale);
    return YES;
}

void _crb_window_center(CRWindowPeer peer, int width, int height) {
    (void)width;
    (void)height; /* the window has its size already */
    _CRWin32Window *w = _cr_peer(peer);
    MONITORINFO monitor = { .cbSize = sizeof(monitor) };
    RECT r;
    if (!w->hwnd || w->fullScreen || IsZoomed(w->hwnd) || IsIconic(w->hwnd) || !GetWindowRect(w->hwnd, &r) ||
        !GetMonitorInfoW(MonitorFromWindow(w->hwnd, MONITOR_DEFAULTTONEAREST), &monitor)) {
        return;
    }
    const RECT *work = &monitor.rcWork;
    int x = work->left + ((work->right - work->left) - (r.right - r.left)) / 2;
    int y = work->top + ((work->bottom - work->top) - (r.bottom - r.top)) / 3;
    SetWindowPos(w->hwnd, NULL, x, y > work->top ? y : work->top, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

BOOL _crb_window_top_left(CRWindowPeer peer, int width, int height, NSPoint *topLeft) {
    (void)width;
    (void)height;
    _CRWin32Window *w = _cr_peer(peer);
    RECT r;
    if (!w->hwnd || !GetWindowRect(w->hwnd, &r)) return NO;
    double scale = _cr_win32_window_scale(w);
    *topLeft = NSMakePoint(r.left / scale, (_cr_primary_height() - r.top) / scale);
    return YES;
}

void _crb_window_move_to(CRWindowPeer peer, NSPoint topLeft, int width, int height) {
    (void)width;
    (void)height;
    _CRWin32Window *w = _cr_peer(peer);
    if (!w->hwnd || w->fullScreen || IsZoomed(w->hwnd) || IsIconic(w->hwnd)) return;
    double scale = _cr_win32_window_scale(w);
    int x = (int)(topLeft.x * scale), y = (int)(_cr_primary_height() - topLeft.y * scale);
    if (w->animated) {
        /* (in two steps the edges which stay where they are would tremble) */
        w->place = (POINT){ x, y };
        w->movesToPlace = YES;
        return;
    }
    SetWindowPos(w->hwnd, NULL, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

void _crb_window_center_over(CRWindowPeer peer, CRWindowPeer other, int width, int height) {
    _CRWin32Window *w = _cr_peer(peer);
    _CRWin32Window *o = other ? _cr_peer(other) : NULL;
    RECT r, orect;
    MONITORINFO monitor = { .cbSize = sizeof(monitor) };
    if (!w->hwnd || !o || o == w || !o->hwnd || !IsWindowVisible(o->hwnd) || IsIconic(o->hwnd) ||
        !GetWindowRect(o->hwnd, &orect) || !GetWindowRect(w->hwnd, &r) ||
        !GetMonitorInfoW(MonitorFromWindow(o->hwnd, MONITOR_DEFAULTTONEAREST), &monitor)) {
        _crb_window_center(peer, width, height);
        return;
    }
    if (w->fullScreen || IsZoomed(w->hwnd) || IsIconic(w->hwnd)) return;
    const RECT *work = &monitor.rcWork;
    int ww = r.right - r.left, wh = r.bottom - r.top;
    int x = orect.left + ((orect.right - orect.left) - ww) / 2;
    int y = orect.top + ((orect.bottom - orect.top) - wh) / 2;
    if (x + ww > work->right) x = work->right - ww;
    if (y + wh > work->bottom) y = work->bottom - wh;
    if (x < work->left) x = work->left;
    if (y < work->top) y = work->top;
    SetWindowPos(w->hwnd, NULL, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

/* --- Focus --- */

void _crb_window_clear_focus(CRWindowPeer peer) {
    _cr_win32_window_set_focus(_cr_peer(peer), nil);
}

void _crb_window_move_focus(CRWindowPeer peer, BOOL forward) {
    _CRWin32Window *w = _cr_peer(peer);
    _cr_win32_window_layout_if_needed(w);
    NSMutableArray<_CRWin32View *> *stops = [NSMutableArray array];
    _cr_win32_view_collect_tab_stops(w->root, stops);
    if (!stops.count) return;
    NSUInteger current = w->focus ? [stops indexOfObject:w->focus] : NSNotFound;
    NSUInteger next;
    if (current == NSNotFound) {
        next = forward ? 0 : stops.count - 1;
    } else {
        next = (current + (forward ? 1 : stops.count - 1)) % stops.count;
    }
    _cr_win32_window_set_focus(w, stops[next]);
    _cr_win32_focused_by_program(stops[next]);
    _cr_win32_show_focus_mark(stops[next]);
}

/* --- Pointer, scale, screens --- */

BOOL _crb_window_pointer_location(CRWindowPeer peer, CRViewPeer content, NSPoint *point) {
    _CRWin32Window *w = _cr_peer(peer);
    POINT screen, client;
    if (!w->hwnd || !GetCursorPos(&screen)) return NO;
    client = screen;
    ScreenToClient(w->hwnd, &client);
    double scale = _cr_win32_window_scale(w);
    double x = client.x / scale, y = client.y / scale;
    RECT r;
    GetClientRect(w->hwnd, &r);
    _CRWin32View *view = _cr_win32_view(content);
    if (view) {
        *point = NSMakePoint(x - view->x, view->y + view->height - y);
    } else {
        *point = NSMakePoint(x, r.bottom / scale - y);
    }
    return PtInRect(&r, client) && WindowFromPoint(screen) == w->hwnd;
}

CGFloat _crb_window_scale(CRWindowPeer peer) {
    return (CGFloat)_cr_win32_window_scale(_cr_peer(peer));
}

BOOL _crb_screen_info(CRWindowPeer peer, NSRect *frame, CGFloat *outScale) {
    HWND hwnd = peer ? _cr_peer(peer)->hwnd : NULL;
    POINT origin = { 0, 0 };
    HMONITOR monitor = hwnd && IsWindowVisible(hwnd) ? MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST)
                                                     : MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO info = { .cbSize = sizeof(info) };
    if (!monitor || !GetMonitorInfoW(monitor, &info)) return NO;
    UINT dpiX = 96, dpiY = 96;
    if (FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &dpiX, &dpiY)) || !dpiX) dpiX = 96;
    double scale = dpiX / 96.0;
    const RECT *r = &info.rcMonitor;
    *frame = NSMakeRect(r->left / scale, (_cr_primary_height() - r->bottom) / scale, (r->right - r->left) / scale,
                        (r->bottom - r->top) / scale);
    *outScale = (CGFloat)scale;
    return YES;
}

typedef struct {
    NSRect *frames, *visibleFrames;
    CGFloat *scales;
    int max, count;
} _CRScreenList;

/* A rectangle of the system (pixels, Y down from the top of the primary monitor) in points, Y up */
static NSRect _cr_screen_rect(const RECT *r, double scale) {
    return NSMakeRect(r->left / scale, (_cr_primary_height() - r->bottom) / scale, (r->right - r->left) / scale,
                      (r->bottom - r->top) / scale);
}

static WINBOOL CALLBACK _cr_screens_cb(HMONITOR monitor, HDC dc, LPRECT rect, LPARAM data) {
    (void)dc;
    (void)rect;
    _CRScreenList *list = (_CRScreenList *)data;
    MONITORINFO info = { .cbSize = sizeof(info) };
    if (list->count >= list->max || !GetMonitorInfoW(monitor, &info)) return TRUE;
    UINT dpiX = 96, dpiY = 96;
    if (FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &dpiX, &dpiY)) || !dpiX) dpiX = 96;
    double scale = dpiX / 96.0;
    int at = list->count++;
    if ((info.dwFlags & MONITORINFOF_PRIMARY) && at > 0) { /* the primary one first */
        for (int i = at; i > 0; i--) {
            list->frames[i] = list->frames[i - 1];
            list->visibleFrames[i] = list->visibleFrames[i - 1];
            list->scales[i] = list->scales[i - 1];
        }
        at = 0;
    }
    list->frames[at] = _cr_screen_rect(&info.rcMonitor, scale);
    list->visibleFrames[at] = _cr_screen_rect(&info.rcWork, scale);
    list->scales[at] = (CGFloat)scale;
    return TRUE;
}

int _crb_screens(NSRect *frames, NSRect *visibleFrames, CGFloat *scales, int max) {
    _CRScreenList list = { frames, visibleFrames, scales, max, 0 };
    if (max <= 0 || !EnumDisplayMonitors(NULL, NULL, _cr_screens_cb, (LPARAM)&list)) return 0;
    return list.count;
}

/* (a window hears of another scale, but no message comes to a program without a window; asking the system is fast) */
BOOL _crb_screens_watch(void) { return NO; }

#endif /* _WIN32 */
