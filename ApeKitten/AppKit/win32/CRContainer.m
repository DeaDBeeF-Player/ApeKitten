/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The scroll view on Windows (backend/_crb_container.h): a peer with a viewport which clips the content and moves it,
 * and the system's SCROLLBARs. Tab views are in CRTabView.m.
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../_CRViewLayout.h"
#import "../backend/_crb_container.h"
#import "../backend/_crb_theme.h"
#include <math.h>

#define CR_SCROLL_MINIMUM 40
#define CR_LINE 18 /* points: a step of the arrows, and of a line of the wheel */

@class _CRWin32Scroll;

@interface _CRWin32Scrollbar : _CRWin32Control {
@public
    __unsafe_unretained _CRWin32Scroll *owner;
    BOOL vertical;
}
@end

@interface _CRWin32Scroll : _CRWin32View {
@public
    _CRWin32Viewport *viewport;
    _CRWin32View *content;
    _CRWin32Scrollbar *vbar, *hbar;
    BOOL allowH, allowV; /* the scrollbars */
    BOOL sideways; /* the content can be wider than what shows, with a scrollbar or without */
    BOOL fitW, fitH, atBottom; /* _crb_scroll_view_set_fit */
    int border; /* the width of the frame: 0, 1 (a line) or 2 (a groove) */
    int barInset; /* how far below the top the vertical scrollbar begins */
    double offsetX, offsetY;
    int shownW, shownH; /* the size of the viewport of which the scroll view was told */
}
- (void)scrollToX:(double)ox y:(double)oy;
- (BOOL)scrollByY:(double)dy; /* NO: nothing moved */
- (void)barMoved:(_CRWin32Scrollbar *)bar code:(unsigned)code;
@end

@implementation _CRWin32Scrollbar

- (BOOL)isTabStop {
    return NO;
}

- (void)scrolled:(unsigned)code {
    [owner barMoved:self code:code];
}

@end

/* The width of a scrollbar, in points */
static int _cr_bar_size(_CRWin32View *v) {
    double scale = _cr_win32_peer_scale(v);
    int pixels = GetSystemMetricsForDpi(SM_CXVSCROLL, (UINT)(scale * 96 + 0.5));
    return pixels > 0 ? (int)(pixels / scale + 0.5) : 16;
}

static void _cr_set_bar(_CRWin32Scrollbar *bar, int size, int page, int position) {
    if (!bar->hwnd) return;
    SCROLLINFO info = { sizeof(info), SIF_RANGE | SIF_PAGE | SIF_POS, 0, size > 0 ? size - 1 : 0, (UINT)page,
                        position, 0 };
    SetScrollInfo(bar->hwnd, SB_CTL, &info, TRUE);
}

@implementation _CRWin32Scroll

- (void)dealloc {
    vbar->owner = nil;
    hbar->owner = nil;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    int min = CR_SCROLL_MINIMUM, nat = CR_SCROLL_MINIMUM;
    /* a direction which does not scroll asks for what the content needs, as GTK does (up and down it always scrolls) */
    if (content && !vertical && !sideways) {
        _crb_view_measure((__bridge CRViewPeer)content, vertical, -1, &min, &nat);
        min += 2 * border;
        nat += 2 * border;
    }
    *minimum = min;
    *natural = nat;
}

- (void)layoutNativeChildren {
    if (view) _CRViewLayoutAllocate((__bridge NSView *)view, (__bridge CRViewPeer)self, width, height);
    int b = border, bar = _cr_bar_size(self);
    int innerW = width - 2 * b, innerH = height - 2 * b;
    if (innerW < 0) innerW = 0;
    if (innerH < 0) innerH = 0;
    int cw = 0, ch = 0;
    CRViewPeer c = (__bridge CRViewPeer)content;
    BOOL itself = [content scrollsItselfWithScroller:allowV]; /* it is given the viewport */
    /* (a document whose frame follows what shows asks for it when it is measured) */
    viewport->width = innerW;
    viewport->height = innerH;
    if (content && (sideways || fitW) && !itself) _crb_view_measure(c, NO, -1, NULL, &cw);
    if (content && !itself) {
        _crb_view_measure(c, YES, fitW || (sideways && cw > innerW) ? cw : innerW, NULL, &ch);
    }
    BOOL needV = allowV && ch > innerH;
    int vw = innerW - (needV ? bar : 0);
    BOOL needH = allowH && cw > vw;
    int vh = innerH - (needH ? bar : 0);
    if (needH && !needV && allowV && ch > vh) {
        needV = YES;
        vw = innerW - bar;
    }
    if (vw < 0) vw = 0;
    if (vh < 0) vh = 0;
    viewport->x = b;
    viewport->y = b;
    viewport->width = vw;
    viewport->height = vh;
    /* the height for the width the content gets */
    if (content && fitW && !itself && (needV || needH)) _crb_view_measure(c, NO, -1, NULL, &cw);
    if (content && !itself && (needV || (fitH && needH))) {
        _crb_view_measure(c, YES, fitW || (sideways && cw > vw) ? cw : vw, NULL, &ch);
    }
    if (content) {
        content->width = fitW || (sideways && cw > vw) ? cw : vw;
        content->height = fitH || ch > vh ? ch : vh;
    }
    int inset = barInset < vh ? barInset : vh;
    vbar->visible = needV;
    vbar->x = b + vw;
    vbar->y = b + inset;
    vbar->width = bar;
    vbar->height = vh - inset;
    hbar->visible = needH;
    hbar->x = b;
    hbar->y = b + vh;
    hbar->width = vw;
    hbar->height = bar;
    [self placeContent];
    /* (also when the scroll view keeps its size: a scrollbar came or went) */
    if (vw == shownW && vh == shownH) return;
    shownW = vw;
    shownH = vh;
    if (view) _CRScrollViewViewportChanged((__bridge NSView *)view);
}

/* Keeps the offsets in range and tells the content and the bars */
- (void)placeContent {
    int cw = content ? content->width : 0, ch = content ? content->height : 0;
    double maxX = cw - viewport->width, maxY = ch - viewport->height;
    offsetX = offsetX > maxX ? maxX : offsetX;
    offsetY = offsetY > maxY ? maxY : offsetY;
    if (offsetX < 0) offsetX = 0;
    if (offsetY < 0) offsetY = 0;
    if (content) {
        content->x = -(int)(offsetX + 0.5);
        content->y = fitH && atBottom && ch < viewport->height ? viewport->height - ch : -(int)(offsetY + 0.5);
        [content contentScrolled];
    }
    _cr_set_bar(vbar, ch, viewport->height, (int)(offsetY + 0.5));
    _cr_set_bar(hbar, cw, viewport->width, (int)(offsetX + 0.5));
}

- (void)scrollToX:(double)ox y:(double)oy {
    int oldX = (int)(offsetX + 0.5), oldY = (int)(offsetY + 0.5);
    offsetX = ox;
    offsetY = oy;
    [self placeContent];
    if (oldX == (int)(offsetX + 0.5) && oldY == (int)(offsetY + 0.5)) return;
    _CRWin32Window *w = _cr_win32_view_window(self);
    if (w && w->hwnd) {
        int left = 0, top = 0;
        if (parent) _cr_win32_view_origin(parent, &left, &top);
        _cr_win32_view_sync_native(self, _cr_win32_window_scale(w), left, top, !parent || _cr_win32_view_shows(parent));
        if (content) _cr_win32_viewport_scrolled(viewport, content);
    }
    if (view) _CRScrollViewScrolled((__bridge NSView *)view);
}

- (BOOL)scrollByY:(double)dy {
    if (!content) return NO;
    int before = (int)(offsetY + 0.5);
    [self scrollToX:offsetX y:offsetY + dy];
    return before != (int)(offsetY + 0.5);
}

- (BOOL)wheelByX:(double)dx y:(double)dy {
    if (!content) return NO;
    BOOL across = dx != 0 && content->width > viewport->width;
    BOOL along = dy != 0 && content->height > viewport->height;
    if (!across && !along) return NO; /* a scroll view around this one may */
    UINT lines = 3;
    SystemParametersInfoW(SPI_GETWHEELSCROLLLINES, 0, &lines, 0);
    double step = lines == WHEEL_PAGESCROLL ? viewport->height : (double)lines * CR_LINE;
    [self scrollToX:offsetX + (across ? dx * step : 0) y:offsetY + (along ? dy * step : 0)];
    return YES;
}

- (void)barMoved:(_CRWin32Scrollbar *)bar code:(unsigned)code {
    double at = bar->vertical ? offsetY : offsetX;
    int page = bar->vertical ? viewport->height : viewport->width;
    int size = !content ? 0 : bar->vertical ? content->height : content->width;
    switch (code) {
        case SB_LINEUP: at -= CR_LINE; break;
        case SB_LINEDOWN: at += CR_LINE; break;
        case SB_PAGEUP: at -= page; break;
        case SB_PAGEDOWN: at += page; break;
        case SB_TOP: at = 0; break;
        case SB_BOTTOM: at = size; break;
        case SB_THUMBTRACK:
        case SB_THUMBPOSITION: {
            SCROLLINFO info = { sizeof(info), SIF_TRACKPOS, 0, 0, 0, 0, 0 };
            if (!GetScrollInfo(bar->hwnd, SB_CTL, &info)) return;
            at = info.nTrackPos;
            break;
        }
        default:
            return;
    }
    [self scrollToX:bar->vertical ? offsetX : at y:bar->vertical ? at : offsetY];
}

- (void)paintInContext:(CGContextRef)c {
    const CRTheme *theme = _crb_theme();
    if (barInset > 0 && vbar->visible) {
        /* the corner beside the header of a table, over the scrollbar: the strip and the line under it go on (as
           NSTableHeaderView draws them) */
        CRThemeRGB strip = theme->viewBackground, line = theme->viewForeground;
        CGContextSetRGBFillColor(c, strip.r, strip.g, strip.b, 1);
        CGContextFillRect(c, CGRectMake(vbar->x, border, vbar->width, barInset));
        CGContextSetRGBFillColor(c, line.r, line.g, line.b, 0.16);
        CGContextFillRect(c, CGRectMake(vbar->x, border + barInset - 1, vbar->width, 1));
    }
    if (!border) return;
    CRThemeRGB fg = theme->windowForeground;
    int groove = border > 1 ? 1 : 0; /* a light line inside of the dark one at the top left, outside at the bottom right */
    CGContextSetLineWidth(c, 1);
    if (groove) {
        CGContextSetRGBStrokeColor(c, 1, 1, 1, theme->dark ? 0.1 : 0.8);
        CGContextStrokeRect(c, CGRectMake(1.5, 1.5, width - 2, height - 2));
    }
    CGContextSetRGBStrokeColor(c, fg.r, fg.g, fg.b, 0.25);
    CGContextStrokeRect(c, CGRectMake(0.5, 0.5, width - 1 - groove, height - 1 - groove));
}

@end

static _CRWin32Scroll *_cr_scroll(CRViewPeer peer) {
    _CRWin32View *v = _cr_win32_view(peer);
    return [v isKindOfClass:[_CRWin32Scroll class]] ? (_CRWin32Scroll *)v : nil;
}

static void _cr_adopt_part(_CRWin32View *parent, _CRWin32View *part) {
    part->parent = parent;
    [parent->children addObject:part];
}

static _CRWin32Scrollbar *_cr_new_bar(_CRWin32Scroll *owner, BOOL vertical) {
    _CRWin32Scrollbar *bar = [[_CRWin32Scrollbar alloc] init];
    bar->owner = owner;
    bar->vertical = vertical;
    bar->visible = NO;
    _cr_win32_native_create(bar, L"SCROLLBAR", vertical ? SBS_VERT : SBS_HORZ, 0);
    _cr_adopt_part(owner, bar);
    return bar;
}

CRViewPeer _crb_scroll_view_create(void) {
    _CRWin32Scroll *s = [[_CRWin32Scroll alloc] init];
    s->expands = YES;
    s->viewport = [[_CRWin32Viewport alloc] init];
    _cr_adopt_part(s, s->viewport);
    s->vbar = _cr_new_bar(s, YES);
    s->hbar = _cr_new_bar(s, NO);
    return (CRViewPeer)CFBridgingRetain(s);
}

BOOL _crb_scroll_view_moves_picture(void) {
    return YES;
}

void _crb_scroll_view_set_content(CRViewPeer peer, CRViewPeer content) {
    _CRWin32Scroll *s = _cr_scroll(peer);
    if (!s) return;
    if (s->content && s->content->parent == s->viewport) {
        s->content->scrolledContent = NO;
        _crb_view_remove_from_parent((__bridge CRViewPeer)s->content);
    }
    _CRWin32View *v = content ? _cr_win32_view(content) : nil;
    s->content = v;
    s->fitW = s->fitH = s->atBottom = NO;
    s->offsetX = 0;
    s->offsetY = 0;
    if (v) {
        if (v->parent) _crb_view_remove_from_parent(content);
        v->scrolledContent = YES;
        _cr_adopt_part(s->viewport, v);
    }
    _cr_win32_schedule_layout(s);
}

void _crb_scroll_view_set_fit(CRViewPeer peer, BOOL width, BOOL height, BOOL atBottom) {
    _CRWin32Scroll *s = _cr_scroll(peer);
    if (!s || !s->content || (s->fitW == width && s->fitH == height && s->atBottom == atBottom)) return;
    s->fitW = width;
    s->fitH = height;
    s->atBottom = atBottom;
    _cr_win32_schedule_layout(s);
}

void _crb_scroll_view_set_scrollers(CRViewPeer peer, BOOL horizontal, BOOL vertical, BOOL sideways) {
    _CRWin32Scroll *s = _cr_scroll(peer);
    sideways = sideways || horizontal;
    if (!s || (s->allowH == horizontal && s->allowV == vertical && s->sideways == sideways)) return;
    s->allowH = horizontal;
    s->allowV = vertical;
    s->sideways = sideways;
    _cr_win32_schedule_layout(s);
}

/* (nothing here scrolls to the focus) */
void _crb_scroll_view_set_scrolls_to_focus(CRViewPeer peer, BOOL scrolls) {
    (void)peer;
    (void)scrolls;
}

void _crb_scroll_view_set_border(CRViewPeer peer, int width) {
    _CRWin32Scroll *s = _cr_scroll(peer);
    if (!s) return;
    s->border = width;
    _cr_win32_schedule_layout(s);
    _cr_win32_view_repaint(s);
}

BOOL _crb_scroll_view_viewport(CRViewPeer peer, NSRect *viewport) {
    _CRWin32Scroll *s = _cr_scroll(peer);
    if (!s || s->viewport->width <= 0 || s->viewport->height <= 0) return NO;
    *viewport = NSMakeRect(s->viewport->x, s->viewport->y, s->viewport->width, s->viewport->height);
    return YES;
}

BOOL _crb_scroll_view_offset(CRViewPeer peer, NSPoint *offset) {
    _CRWin32Scroll *s = _cr_scroll(peer);
    if (!s) return NO;
    *offset = NSMakePoint((int)(s->offsetX + 0.5), (int)(s->offsetY + 0.5));
    return YES;
}

void _crb_scroll_view_scroll_to(CRViewPeer peer, NSPoint offset) {
    [_cr_scroll(peer) scrollToX:offset.x y:offset.y];
}

void _crb_scroll_view_expect_content_size(CRViewPeer peer, NSSize size, NSSize shown, NSPoint offset) {
    _CRWin32Scroll *s = _cr_scroll(peer);
    if (!s || !s->content) return;
    s->content->width = (int)MAX(size.width, shown.width);
    s->content->height = (int)MAX(size.height, shown.height);
    [s scrollToX:offset.x y:offset.y];
    _cr_win32_schedule_layout(s);
}

void _crb_scroll_view_set_scroller_inset(CRViewPeer peer, int top) {
    _CRWin32Scroll *s = _cr_scroll(peer);
    if (!s || s->barInset == top) return;
    s->barInset = top;
    _cr_win32_schedule_layout(s);
    _cr_win32_view_repaint(s); /* (the strip beside the header) */
}

#endif /* _WIN32 */
