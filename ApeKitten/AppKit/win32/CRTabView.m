/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The tab view on Windows (backend/_crb_container.h): the system's tab control as the row of tabs, and below it a
 * frame which the peer paints, with the page of the selected tab. The control is the row of the tabs only (above the
 * frame, since what a window paints under a child window does not show) and as wide as the tab view, so that it never
 * scrolls its tabs. The geometry is that of an NSTabView, so that a page has the same size.
 * Tabs are at the top whatever the position asked for, or there are none.
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../_CRViewLayout.h"
#import "../backend/_crb_container.h"
#import "../backend/_crb_theme.h"
#include <math.h>
#include <stdlib.h>

/* Points from the top of the frame to the tabs, and their height with the control's margin */
#define CR_TAB_TOP 6
#define CR_TAB_HEIGHT 26

@interface _CRWin32TabView : _CRWin32Control {
@public
    NSMutableArray *pages; /* _CRWin32View, NSNull for an empty page */
    _CRWin32View *shown;   /* the one which is a child */
    NSInteger selected;    /* -1: none */
    NSInteger position, border;
}
@end

@implementation _CRWin32TabView

/* NSTabPositionNone */
- (BOOL)bare {
    return position == 0;
}

- (void)contentInsets:(CGFloat *)c alignment:(CGFloat *)a {
    /* measured on macOS: top, left, bottom, right */
    static const CGFloat tabs[] = { 33, 10, 13, 10 }, tabsAlignment[] = { 6, 7, 10, 7 };
    static const CGFloat none[] = { 0, 0, 0, 0 }, line[] = { 1, 1, 1, 1 };
    static const CGFloat bezel[] = { 7, 10, 13, 10 }, bezelAlignment[] = { 2, 4, 4, 4 };
    const CGFloat *content = tabs, *alignment = tabsAlignment;
    if ([self bare]) {
        content = border == 0 ? none : border == 1 ? line : bezel;
        alignment = border == 2 ? bezelAlignment : none;
    }
    for (int i = 0; i < 4; i++) {
        c[i] = content[i];
        a[i] = alignment[i];
    }
}

/* The width of the row of tabs in pixels */
- (int)tabsWidth {
    int count = hwnd ? (int)SendMessageW(hwnd, TCM_GETITEMCOUNT, 0, 0) : 0;
    if (count <= 0) return 0;
    RECT first, last;
    SendMessageW(hwnd, TCM_GETITEMRECT, 0, (LPARAM)&first);
    SendMessageW(hwnd, TCM_GETITEMRECT, (WPARAM)(count - 1), (LPARAM)&last);
    /* (a control which has scrolled its tabs tells the places they have now) */
    return (int)(last.right - first.left) + 4;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    CGFloat c[4], a[4];
    [self contentInsets:c alignment:a];
    int page = 0;
    /* (the height of a page with text which wraps depends on its width) */
    int across = vertical && forSize > 0 ? MAX(forSize - (int)(c[1] + c[3]), 1) : -1;
    if (shown) _crb_view_measure((__bridge CRViewPeer)shown, vertical, across, &page, NULL);
    int size = page + (int)(vertical ? c[0] + c[2] : c[1] + c[3]);
    if (!vertical && ![self bare]) {
        double scale = _cr_win32_peer_scale(self);
        _cr_win32_native_apply_font(self, scale);
        int tabs = (int)ceil([self tabsWidth] / scale) + (int)(c[1] + c[3]);
        if (tabs > size) size = tabs;
    }
    *minimum = *natural = size;
}

- (void)layoutNativeChildren {
    if (view) [(__bridge NSView *)view _layoutSubviewsWidth:width height:height];
}

- (void)fontChanged {
    /* the height of a tab, for this scale; the width follows the label */
    int tall = (int)((CR_TAB_HEIGHT - 2) * fontScale + 0.5);
    SendMessageW(hwnd, TCM_SETITEMSIZE, 0, MAKELPARAM(0, tall));
}

- (RECT)nativeRectForFrame:(RECT)frame scale:(double)scale {
    CGFloat c[4], a[4];
    [self contentInsets:c alignment:a];
    RECT r;
    r.left = frame.left + (LONG)(a[1] * scale + 0.5);
    r.top = frame.top + (LONG)(CR_TAB_TOP * scale + 0.5);
    r.bottom = r.top + (LONG)(CR_TAB_HEIGHT * scale + 0.5);
    /* All the width the tab view has, whatever the tabs measure: the system's control decides what it needs from its
       own metrics (the font, the theme, the padding at the DPI of its window) which are not those at the time it was
       asked, and a control which is too narrow by a few pixels scrolls its tabs and shows arrows. What it leaves free
       to the right of the tabs it fills with its parent's picture (WM_ERASEBKGND of the window). */
    LONG room = frame.right - (LONG)(a[3] * scale + 0.5) - r.left;
    r.right = r.left + (room > 0 ? room : 0);
    return r;
}

- (void)paintInContext:(CGContextRef)context {
    CGFloat c[4], a[4];
    [self contentInsets:c alignment:a];
    if ([self bare] && border == 0) return;
    CGFloat top = [self bare] ? a[0] : CR_TAB_TOP + CR_TAB_HEIGHT;
    CGFloat w = width - a[1] - a[3], h = height - top - a[2];
    if (w <= 1 || h <= 1) return;
    CRThemeRGB fg = _crb_theme()->windowForeground;
    CGContextSetRGBStrokeColor(context, fg.r, fg.g, fg.b, 0.25);
    CGContextSetLineWidth(context, 1);
    CGContextStrokeRect(context, CGRectMake(a[1] + 0.5, top + 0.5, w - 1, h - 1));
}

- (void)notified:(const NMHDR *)header {
    if (header->code != (UINT)TCN_SELCHANGE) return;
    NSInteger now = (NSInteger)SendMessageW(hwnd, TCM_GETCURSEL, 0, 0);
    /* the shared code decides, and then says what is selected */
    SendMessageW(hwnd, TCM_SETCURSEL, (WPARAM)selected, 0);
    if (view && now >= 0) _CRTabViewPageSwitched(view, now);
}

/* --- The page which is a child --- */

- (void)show:(NSInteger)index {
    id page = index >= 0 && index < (NSInteger)pages.count ? pages[(NSUInteger)index] : nil;
    _CRWin32View *next = [page isKindOfClass:[_CRWin32View class]] ? page : nil;
    if (next == shown && (!next || next->parent == self)) return;
    if (shown && shown->parent == self) _crb_view_remove_from_parent((__bridge CRViewPeer)shown);
    shown = next;
    if (next) {
        if (next->parent) _crb_view_remove_from_parent((__bridge CRViewPeer)next);
        next->parent = self;
        [children addObject:next];
    }
}

@end

static _CRWin32TabView *_cr_tabs(CRViewPeer peer) {
    _CRWin32View *v = _cr_win32_view(peer);
    return [v isKindOfClass:[_CRWin32TabView class]] ? (_CRWin32TabView *)v : nil;
}

/* The label as the control takes it: UTF-16, with every '&' doubled so that it shows */
static WCHAR *_cr_tab_label(NSString *label) {
    return _cr_win32_wstring([label ?: @"" stringByReplacingOccurrencesOfString:@"&" withString:@"&&"]);
}

static void _cr_tabs_changed(_CRWin32TabView *t) {
    _cr_win32_schedule_layout(t);
    _cr_win32_control_changed(t);
}

CRViewPeer _crb_tab_view_create(void) {
    _CRWin32TabView *t = [[_CRWin32TabView alloc] init];
    t->pages = [NSMutableArray array];
    t->selected = -1;
    t->position = 1; /* NSTabPositionTop */
    t->border = 2;   /* NSTabViewBorderTypeBezel */
    _cr_win32_native_create(t, WC_TABCONTROLW, WS_TABSTOP, 0);
    return (CRViewPeer)CFBridgingRetain(t);
}

/* The NSView is the peer's `view`, which _crb_view_adopt and _crb_view_release set */
void _crb_tab_view_set_owner(CRViewPeer peer, void *tabView) {
    (void)peer;
    (void)tabView;
}

void _crb_tab_view_insert(CRViewPeer peer, CRViewPeer page, NSString *label, NSInteger index) {
    _CRWin32TabView *t = _cr_tabs(peer);
    if (!t) return;
    if (index < 0 || index > (NSInteger)t->pages.count) index = (NSInteger)t->pages.count;
    id record = page ? (id)_cr_win32_view(page) : [NSNull null];
    if (page) _crb_view_remove_from_parent(page);
    [t->pages insertObject:record atIndex:(NSUInteger)index];
    WCHAR *text = _cr_tab_label(label);
    TCITEMW item = { 0 };
    item.mask = TCIF_TEXT;
    item.pszText = text;
    SendMessageW(t->hwnd, TCM_INSERTITEMW, (WPARAM)index, (LPARAM)&item);
    free(text);
    if (t->selected >= index) t->selected++;
    SendMessageW(t->hwnd, TCM_SETCURSEL, (WPARAM)t->selected, 0);
    _cr_tabs_changed(t);
}

void _crb_tab_view_remove(CRViewPeer peer, NSInteger index) {
    _CRWin32TabView *t = _cr_tabs(peer);
    if (!t || index < 0 || index >= (NSInteger)t->pages.count) return;
    if (t->pages[(NSUInteger)index] == t->shown) [t show:-1];
    [t->pages removeObjectAtIndex:(NSUInteger)index];
    SendMessageW(t->hwnd, TCM_DELETEITEM, (WPARAM)index, 0);
    if (t->selected == index) t->selected = -1;
    else if (t->selected > index) t->selected--;
    SendMessageW(t->hwnd, TCM_SETCURSEL, (WPARAM)t->selected, 0);
    _cr_tabs_changed(t);
}

void _crb_tab_view_select(CRViewPeer peer, NSInteger index) {
    _CRWin32TabView *t = _cr_tabs(peer);
    if (!t || index < 0 || index >= (NSInteger)t->pages.count) return;
    t->selected = index;
    SendMessageW(t->hwnd, TCM_SETCURSEL, (WPARAM)index, 0);
    [t show:index];
    _cr_tabs_changed(t);
}

void _crb_tab_view_set_label(CRViewPeer peer, NSInteger index, NSString *label) {
    _CRWin32TabView *t = _cr_tabs(peer);
    if (!t) return;
    WCHAR *text = _cr_tab_label(label);
    TCITEMW item = { 0 };
    item.mask = TCIF_TEXT;
    item.pszText = text;
    SendMessageW(t->hwnd, TCM_SETITEMW, (WPARAM)index, (LPARAM)&item);
    free(text);
    _cr_tabs_changed(t);
}

void _crb_tab_view_set_style(CRViewPeer peer, NSInteger position, NSInteger border) {
    _CRWin32TabView *t = _cr_tabs(peer);
    if (!t) return;
    t->position = position;
    t->border = border;
    t->inert = [t bare]; /* the control of a tab view without tabs does not show and takes no focus */
    _cr_tabs_changed(t);
}

void _crb_tab_view_insets(CRViewPeer peer, CGFloat content[4], CGFloat alignment[4]) {
    [_cr_tabs(peer) contentInsets:content alignment:alignment];
}

NSInteger _crb_tab_view_item_at(CRViewPeer peer, double x, double y) {
    _CRWin32TabView *t = _cr_tabs(peer);
    if (!t || [t bare]) return -1;
    double scale = _cr_win32_peer_scale(t);
    _cr_win32_native_apply_font(t, scale);
    CGFloat c[4], a[4];
    [t contentInsets:c alignment:a];
    TCHITTESTINFO hit = { { (LONG)((x - a[1]) * scale), (LONG)((y - CR_TAB_TOP) * scale) }, 0 };
    return (NSInteger)SendMessageW(t->hwnd, TCM_HITTEST, 0, (LPARAM)&hit);
}

#endif /* _WIN32 */
