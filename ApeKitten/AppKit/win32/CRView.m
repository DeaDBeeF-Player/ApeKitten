/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The Win32 side of a view (backend/_crb_view.h, _crb_layout.h): the peers, their tree, painting it, and what the
 * layout code asks of them. See _cr_win32_ui.h.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import <objc/runtime.h>
#import "../backend/_crb_container.h"
#import "../backend/_crb_control.h"
#import "../backend/_crb_drawing.h"

@implementation _CRWin32View

- (instancetype)init {
    self = [super init];
    if (self) {
        children = [NSMutableArray array];
        requestWidth = -1;
        requestHeight = -1;
        opacity = 1;
        visible = YES;
    }
    return self;
}

- (void)dealloc {
    for (_CRWin32View *child in children) child->parent = nil;
    if (tipControl) DestroyWindow(tipControl);
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    *minimum = 0;
    *natural = 0;
    if (view && hostsSubviews) {
        _CRViewLayoutMeasure((__bridge NSView *)view, (__bridge CRViewPeer)self, vertical, forSize, minimum, natural);
    }
}

- (int)baselineForNaturalHeight:(int)natural {
    (void)natural;
    return -1;
}

- (void)paintInContext:(CGContextRef)context {
    if (!view || !hostsSubviews) return;
    NSView *owner = (__bridge NSView *)view;
    if (!_CRViewNeedsDraw(owner, hasDraw, width, height)) return;
    CGContextSaveGState(context);
    _CRViewDraw(owner, hasDraw, context, width, height);
    CGContextRestoreGState(context);
}

- (BOOL)isTabStop {
    return view && _CRViewIsTabStop((__bridge NSView *)view);
}

- (_CRWin32View *)focusTarget {
    return self;
}

- (BOOL)keepsKeyEscape:(BOOL)escape {
    (void)escape;
    return NO;
}

- (BOOL)heightDependsOnWidth {
    return view && hostsSubviews && _CRViewLayoutDependsOnWidth((__bridge NSView *)view, (__bridge CRViewPeer)self);
}

- (void)layoutNativeChildren {}

- (void)syncNativeAtScale:(double)scale x:(int)px y:(int)py shown:(BOOL)shown {
    (void)scale;
    (void)px;
    (void)py;
    (void)shown;
}

- (CRNativeChange)nativeChangeAtScale:(double)scale x:(int)px y:(int)py shown:(BOOL)shown {
    (void)scale;
    (void)px;
    (void)py;
    (void)shown;
    return CRNativeStays;
}

- (void)parkNative {}

- (void)pointerPressed:(unsigned)button clicks:(int)clicks modifiers:(NSEventModifierFlags)flags x:(double)px
                     y:(double)py {
    (void)button;
    (void)clicks;
    (void)flags;
    (void)px;
    (void)py;
}

- (void)pointerDraggedByX:(double)dx y:(double)dy {
    (void)dx;
    (void)dy;
}

- (void)pointerReleased {}

- (void)paintOverChildrenInContext:(CGContextRef)context {
    (void)context;
}

- (BOOL)keyUnused:(CRKey)key modifiers:(NSEventModifierFlags)flags {
    (void)key;
    (void)flags;
    return NO;
}

- (BOOL)wheelByX:(double)dx y:(double)dy {
    (void)dx;
    (void)dy;
    return NO;
}

- (void)contentScrolled {}

- (BOOL)scrollsItselfWithScroller:(BOOL)allowed {
    (void)allowed;
    return NO;
}

- (BOOL)onEmphasizedSelection {
    return [parent onEmphasizedSelection];
}

- (BOOL)onSourceListHeading {
    return [parent onSourceListHeading];
}

@end

/* --- The tree --- */

CRViewPeer _cr_win32_view_new(void) {
    return (CRViewPeer)CFBridgingRetain([[_CRWin32View alloc] init]);
}

_CRWin32View *_cr_win32_view_origin(_CRWin32View *v, int *x, int *y) {
    int ox = 0, oy = 0;
    while (v->parent) {
        ox += v->x;
        oy += v->y;
        v = v->parent;
    }
    *x = ox;
    *y = oy;
    return v;
}

_CRWin32Window *_cr_win32_view_window(_CRWin32View *v) {
    if (!v) return nil;
    while (v->parent) v = v->parent;
    return v->window;
}

NSView *_cr_win32_view_nsview(_CRWin32View *v) {
    for (; v; v = v->parent) {
        if (v->view) return (__bridge NSView *)v->view;
    }
    return nil;
}

_CRWin32View *_cr_win32_view_at(_CRWin32View *v, double px, double py) {
    if (!v->visible || v->paneHidden) return nil;
    if (px < v->x || py < v->y || px >= v->x + v->width || py >= v->y + v->height) return nil;
    for (NSUInteger i = v->children.count; i > 0; i--) {
        _CRWin32View *hit = _cr_win32_view_at(v->children[i - 1], px - v->x, py - v->y);
        if (hit) return hit;
    }
    return v;
}

BOOL _cr_win32_view_clips_children(_CRWin32View *v) {
    return v->clips || !v->hostsSubviews || !v->view || ((__bridge NSView *)v->view).clipsToBounds;
}

void _cr_win32_view_paint(_CRWin32View *v, CGContextRef context, NSRect visible) {
    if (!v->visible || v->paneHidden || v->opacity <= 0 || v->width <= 0 || v->height <= 0) return;
    /* what of the peer can show: rows which are scrolled away are not painted */
    double left = MAX(visible.origin.x, v->x), top = MAX(visible.origin.y, v->y);
    double right = MIN(visible.origin.x + visible.size.width, v->x + v->width);
    double bottom = MIN(visible.origin.y + visible.size.height, v->y + v->height);
    BOOL shows = right > left && bottom > top;
    /* (what is in a peer which does not clip, and the shadow of its layer, can show where the peer itself does not) */
    CGRect shadowRect;
    BOOL shadow = v->view && v->hostsSubviews &&
                  _CRViewHasShadow((__bridge NSView *)v->view, v->width, v->height, &shadowRect);
    BOOL clips = (v->children.count == 0 && !shadow) || _cr_win32_view_clips_children(v);
    if (!shows && clips) return;
    NSRect part = clips ? NSMakeRect(left - v->x, top - v->y, right - left, bottom - top)
                        : NSOffsetRect(visible, -v->x, -v->y);
    CGRect bounds = CGRectMake(0, 0, v->width, v->height);
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, v->x, v->y);
    if (clips) CGContextClipToRect(context, bounds);
    double opacity = v->opacity; /* (painting can change it, for the next time) */
    if (opacity < 1) _crb_begin_group(context);
    if (shadow) _CRViewDrawShadow((__bridge NSView *)v->view, context, v->width, v->height);
    /* what else the peer paints itself stays inside of it in any case */
    if (shows) {
        CGContextSaveGState(context);
        if (!clips) CGContextClipToRect(context, bounds);
        [v paintInContext:context];
        CGContextRestoreGState(context);
    }
    CGContextSaveGState(context);
    /* (a native control in v is a window of its own, which the corners do not cut) */
    if (v->view && v->hostsSubviews) _CRViewClipToLayer((__bridge NSView *)v->view, context, v->width, v->height);
    for (_CRWin32View *child in [v->children copy]) _cr_win32_view_paint(child, context, part);
    CGContextRestoreGState(context);
    if (shows) {
        CGContextSaveGState(context);
        if (!clips) CGContextClipToRect(context, bounds);
        /* (the native controls in v are over the border too) */
        if (v->view && v->hostsSubviews) _CRViewDrawBorder((__bridge NSView *)v->view, context, v->width, v->height);
        [v paintOverChildrenInContext:context];
        CGContextRestoreGState(context);
    }
    if (opacity < 1) _crb_end_group(context, opacity);
    CGContextRestoreGState(context);
}

static unsigned g_sizesGeneration = 1;
static unsigned g_layoutTheme = 1;

void _cr_win32_layouts_changed(void) {
    g_layoutTheme++;
    g_sizesGeneration++;
}

BOOL _cr_win32_view_is_laid_out(_CRWin32View *v) {
    return v->laidOutGeneration == g_sizesGeneration && v->laidOutWidth == v->width && v->laidOutHeight == v->height;
}

void _cr_win32_view_layout(_CRWin32View *v) {
    if (!v->visible || v->paneHidden) return;
    _CRWin32Window *w = v->clips || v->layoutInside ? _cr_win32_view_window(v) : nil;
    if (w && w->slidingPane == v && _cr_win32_view_is_laid_out(v)) return;
    if (v->layoutInside) {
        double scale = w ? _cr_win32_window_scale(w) : 0;
        if (!v->layoutAsked && v->laidOutTheme == g_layoutTheme && v->laidOutScale == scale &&
            v->laidOutWidth == v->width && v->laidOutHeight == v->height) return;
        v->laidOutTheme = g_layoutTheme;
        v->laidOutScale = scale;
    }
    v->layoutAsked = NO; /* (what asks while it is laid out counts for the next time) */
    v->laidOutGeneration = g_sizesGeneration;
    v->laidOutWidth = v->width;
    v->laidOutHeight = v->height;
    if (v->view && v->hostsSubviews && v->width > 0 && v->height > 0) {
        NSView *owner = (__bridge NSView *)v->view;
        _CRViewLayoutAllocate(owner, (__bridge CRViewPeer)v, v->width, v->height);
    }
    [v layoutNativeChildren];
    for (_CRWin32View *child in [v->children copy]) _cr_win32_view_layout(child);
}

void _cr_win32_view_sync_native(_CRWin32View *v, double scale, int originX, int originY, BOOL shown) {
    int x = originX + v->x, y = originY + v->y;
    shown = shown && v->visible && !v->paneHidden && v->opacity > 0;
    [v syncNativeAtScale:scale x:x y:y shown:shown];
    v->clipsNative = _cr_win32_view_clips_children(v);
    for (_CRWin32View *child in v->children) _cr_win32_view_sync_native(child, scale, x, y, shown);
}

CRNativeChange _cr_win32_view_native_change(_CRWin32View *v, double scale, int originX, int originY, BOOL shown) {
    int x = originX + v->x, y = originY + v->y;
    shown = shown && v->visible && !v->paneHidden && v->opacity > 0;
    CRNativeChange most = v->hwnd ? [v nativeChangeAtScale:scale x:x y:y shown:shown] : CRNativeStays;
    for (_CRWin32View *child in v->children) {
        if (most == CRNativeComesOrGoes) break;
        /* (not inside of MAX, which would look at the child twice, and at what is in it four times) */
        CRNativeChange change = _cr_win32_view_native_change(child, scale, x, y, shown);
        most = MAX(most, change);
    }
    return most;
}

void _cr_win32_view_park_native(_CRWin32View *v) {
    [v parkNative];
    for (_CRWin32View *child in v->children) _cr_win32_view_park_native(child);
}

static void _cr_leave_native(_CRWin32Window *w, _CRWin32View *v) {
    if (v->hwnd && GetParent(v->hwnd) == w->hwnd && IsWindowVisible(v->hwnd)) {
        if (!w->leaving) w->leaving = [NSMutableArray array];
        if (![w->leaving containsObject:v]) [w->leaving addObject:v];
    } else {
        [v parkNative];
    }
    for (_CRWin32View *child in v->children) _cr_leave_native(w, child);
}

void _cr_win32_view_leave_native(_CRWin32View *v) {
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (w && _cr_win32_window_keeps_picture(w)) _cr_leave_native(w, v);
    else _cr_win32_view_park_native(v);
}

void _cr_win32_view_collect_tab_stops(_CRWin32View *v, NSMutableArray<_CRWin32View *> *out) {
    if (!v->visible || v->paneHidden) return;
    if ([v isTabStop]) [out addObject:v];
    NSUInteger count = v->children.count;
    if (!count) return;
    NSRect *rects = malloc(count * sizeof(NSRect));
    NSUInteger *order = malloc(count * sizeof(NSUInteger));
    for (NSUInteger i = 0; i < count; i++) {
        _CRWin32View *child = v->children[i];
        rects[i] = NSMakeRect(child->x, child->y, child->width, child->height);
    }
    _CRKeyViewOrder(rects, count, order);
    for (NSUInteger i = 0; i < count; i++) _cr_win32_view_collect_tab_stops(v->children[order[i]], out);
    free(rects);
    free(order);
}

/* --- Sizes which are kept ---
   One layout of a window asks for the same sizes many times: the least size of the window, the size of what a scroll view
   shows (with and without scrollers), the solver for each of the two axes and once more for the frames. Measuring a view
   with constraints measures all that is in it, and measuring a text is slow. As GTK does it, a size is good until a
   layout is asked for. */

static BOOL g_sizesKept; /* (g_sizesGeneration: which ones, see above) */

void _cr_win32_sizes_changed(void) {
    g_sizesGeneration++;
}

BOOL _cr_win32_keep_sizes(BOOL keep) {
    BOOL was = g_sizesKept;
    g_sizesKept = keep;
    return was;
}

static void _cr_measure_peer(_CRWin32View *v, BOOL vertical, int forSize, int *minimum, int *natural) {
    /* (a view which lays its subviews out itself, such as a table, may go by more than is noted here) */
    if (!g_sizesKept || v->customLayout) {
        [v measureVertical:vertical forSize:forSize minimum:minimum natural:natural];
        return;
    }
    /* (a document may follow the size of what shows of it) */
    int shownWidth = v->scrolledContent && v->parent ? v->parent->width : 0;
    int shownHeight = v->scrolledContent && v->parent ? v->parent->height : 0;
    if (v->measuredGeneration != g_sizesGeneration) v->measuredCount = 0;
    for (unsigned i = 0; i < v->measuredCount && i < CR_MEASURED_COUNT; i++) {
        const _CRWin32Measured *m = &v->measured[i];
        if (m->vertical != vertical || m->forSize != forSize || m->shownWidth != shownWidth ||
            m->shownHeight != shownHeight) continue;
        *minimum = m->minimum;
        *natural = m->natural;
        return;
    }
    unsigned generation = g_sizesGeneration;
    [v measureVertical:vertical forSize:forSize minimum:minimum natural:natural];
    if (generation != g_sizesGeneration) return; /* measuring it changed something */
    v->measuredGeneration = generation;
    v->measured[v->measuredCount++ % CR_MEASURED_COUNT] =
        (_CRWin32Measured){ vertical, forSize, shownWidth, shownHeight, *minimum, *natural };
}

/* v asks for a layout. part: what is laid out for it, nil: the window */
static void _cr_ask_for_layout(_CRWin32View *v, _CRWin32View *part) {
    _cr_win32_sizes_changed();
    for (_CRWin32View *a = v; a; a = a->parent) a->layoutAsked = YES;
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (!w) return;
    if (part) _cr_win32_window_schedule_part(w, part);
    else _cr_win32_window_schedule_layout(w);
}

void _cr_win32_schedule_layout(_CRWin32View *v) {
    _CRWin32View *part = v;
    while (part && !part->layoutInside) part = part->parent;
    _cr_ask_for_layout(v, part);
}

/* A child comes into p or leaves it. One which is laid out by itself changes nothing around p. */
static void _cr_schedule_layout_for_child(_CRWin32View *p, _CRWin32View *child) {
    if (!child->layoutInside) {
        _cr_win32_schedule_layout(p);
        return;
    }
    child->layoutAsked = YES;
    _cr_ask_for_layout(p, p);
}

void _crb_view_set_layout_inside(CRViewPeer peer, BOOL inside) {
    _cr_win32_view(peer)->layoutInside = inside;
}

BOOL _crb_view_has_layout_inside(CRViewPeer peer) {
    return peer && _cr_win32_view(peer)->layoutInside;
}

/* --- Life --- */

CRViewPeer _crb_view_create(void *view, BOOL hasDraw, BOOL hasCustomLayout) {
    CRViewPeer peer = _cr_win32_view_new();
    _CRWin32View *v = _cr_win32_view(peer);
    v->view = view;
    v->hostsSubviews = YES;
    v->hasDraw = hasDraw;
    v->customLayout = hasCustomLayout;
    return peer;
}

void _crb_view_adopt(CRViewPeer peer, void *view) {
    _cr_win32_view(peer)->view = view;
}

void _crb_view_release(CRViewPeer peer, void *view) {
    _CRWin32View *v = (_CRWin32View *)CFBridgingRelease(peer);
    if (v->view != view) return; /* the root of a window, held by its frame view */
    v->view = NULL;
    _crb_view_remove_from_parent((__bridge CRViewPeer)v);
}

/* --- Parent and order --- */

void _crb_view_add_child(CRViewPeer parent, CRViewPeer child) {
    _CRWin32View *p = _cr_win32_view(parent), *c = _cr_win32_view(child);
    if (!p->hostsSubviews || c->parent) return;
    c->parent = p;
    [p->children addObject:c];
    _cr_schedule_layout_for_child(p, c);
}

void _crb_view_restack(CRViewPeer peer, CRViewPeer sibling, BOOL above) {
    _CRWin32View *v = _cr_win32_view(peer), *s = _cr_win32_view(sibling);
    _CRWin32View *p = v->parent;
    if (!p || v == s || s->parent != p) return;
    [p->children removeObject:v];
    NSUInteger at = [p->children indexOfObject:s];
    [p->children insertObject:v atIndex:above ? at + 1 : at];
    /* the native windows are restacked after the layout */
    _cr_win32_schedule_layout(p);
    _crb_view_invalidate(peer);
}

/* The native windows are children of the window, each new one on top: they are put into the order of the tree, from
   the bottom. *below is the one which the next has to be above. */
void _cr_win32_view_stack_native(_CRWin32View *v, HWND window, HWND *below) {
    HWND hwnd = v->hwnd;
    if (hwnd && GetParent(hwnd) == window) {
        if (*below) {
            HWND h = GetWindow(*below, GW_HWNDPREV);
            while (h && h != hwnd) h = GetWindow(h, GW_HWNDPREV);
            /* just above the one below (no window there: on top) */
            if (!h) {
                _CRWin32Window *w = _cr_win32_view_window(v);
                BOOL quiet = w && w->quiet;
                SetWindowPos(hwnd, GetWindow(*below, GW_HWNDPREV), 0, 0, 0, 0,
                             SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | (quiet ? SWP_NOREDRAW : 0));
                if (quiet && IsWindowVisible(hwnd) && ![w->arrived containsObject:v]) [w->arrived addObject:v];
            }
        }
        *below = hwnd;
    }
    for (_CRWin32View *child in v->children) _cr_win32_view_stack_native(child, window, below);
}

void _crb_view_remove_from_parent(CRViewPeer peer) {
    _CRWin32View *v = _cr_win32_view(peer);
    _CRWin32View *p = v->parent;
    if (!p) return;
    _crb_view_drop_focus(peer);
    _cr_schedule_layout_for_child(p, v);
    _cr_win32_view_leaves(v);
    _cr_win32_view_leave_native(v);
    v->parent = nil;
    [p->children removeObject:v];
}

void _crb_view_replace_peer(CRViewPeer oldPeer, CRViewPeer newPeer, void *view) {
    _CRWin32View *old = _cr_win32_view(oldPeer), *neu = _cr_win32_view(newPeer);
    _CRWin32View *p = old->parent;
    neu->requestWidth = old->requestWidth;
    neu->requestHeight = old->requestHeight;
    neu->expands = old->expands;
    if (p) {
        neu->x = old->x;
        neu->y = old->y;
        neu->width = old->width;
        neu->height = old->height;
        neu->paneHidden = old->paneHidden;
        neu->clips = old->clips;
        neu->scrolledContent = old->scrolledContent;
        /* the native windows overlap in an order of their own */
        _CRWin32Window *w = _cr_win32_view_window(old);
        if (w && w->hwnd && old->hwnd && neu->hwnd && GetParent(old->hwnd) == w->hwnd) {
            SetParent(neu->hwnd, w->hwnd);
            SetWindowPos(neu->hwnd, old->hwnd, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        }
        if (w && w->content == old) w->content = neu;
        neu->parent = p;
        [p->children insertObject:neu atIndex:[p->children indexOfObject:old]];
    }
    _crb_view_release(oldPeer, view); /* takes it out of the parent */
}

/* --- Frame and visibility --- */

void _crb_view_size(CRViewPeer peer, int *width, int *height) {
    _CRWin32View *v = _cr_win32_view(peer);
    *width = v->width;
    *height = v->height;
}

void _crb_view_queue_place(CRViewPeer peer) {
    _cr_win32_schedule_layout(_cr_win32_view(peer));
}

void _crb_view_set_visible(CRViewPeer peer, BOOL visible) {
    _CRWin32View *v = _cr_win32_view(peer);
    if (v->visible == visible) return;
    v->visible = visible;
    if (v->hwnd && !visible) {
        _CRWin32Window *w = _cr_win32_view_window(v);
        /* (else the layout hides it) */
        if (!w || !_cr_win32_window_keeps_picture(w)) ShowWindow(v->hwnd, SW_HIDE);
    }
    _cr_win32_schedule_layout(v);
    _crb_view_invalidate(peer);
}

BOOL _crb_view_is_visible(CRViewPeer peer) {
    for (_CRWin32View *v = _cr_win32_view(peer); v; v = v->parent) {
        if (!v->visible || v->paneHidden) return NO;
    }
    return YES;
}

BOOL _cr_win32_view_shows(_CRWin32View *v) {
    for (; v; v = v->parent) {
        if (!v->visible || v->paneHidden || v->opacity <= 0) return NO;
    }
    return YES;
}

/* A native control is a window of its own, which the system draws over the painting: it cannot be faded with the views
   around it, and shows as long as they are not faded to nothing */
void _crb_view_set_opacity(CRViewPeer peer, CGFloat opacity) {
    _CRWin32View *v = _cr_win32_view(peer);
    if (v->opacity == opacity) return;
    BOOL showed = v->opacity > 0;
    v->opacity = opacity;
    if (showed != (opacity > 0)) _cr_win32_schedule_layout(v);
    _crb_view_invalidate(peer);
}

/* What the window does not paint: the native controls */
static void _cr_invalidate_native(_CRWin32View *v) {
    _CRWin32Window *w = _cr_win32_view_window(v);
    /* the view clips now, or no longer: the native controls in it are cut off by the layout of the window */
    if (w && !w->inLayout && v->children.count > 0 && _cr_win32_view_clips_children(v) != v->clipsNative) {
        _cr_win32_window_schedule_layout(w);
    }
    if (v->hwnd) InvalidateRect(v->hwnd, NULL, TRUE);
}

void _crb_view_invalidate(CRViewPeer peer) {
    _cr_win32_view_repaint(_cr_win32_view(peer));
    _cr_invalidate_native(_cr_win32_view(peer));
}

void _crb_view_invalidate_rect(CRViewPeer peer, double x, double y, double width, double height) {
    _cr_win32_view_repaint_part(_cr_win32_view(peer), NSMakeRect(x, y, width, height));
    _cr_invalidate_native(_cr_win32_view(peer));
}

BOOL _crb_view_paint_keeps_hidden_parts(void) {
    /* only what shows is in the back buffer */
    return NO;
}

void _crb_view_paint_picture(CRViewPeer peer, CGContextRef c) {
    _CRWin32View *v = _cr_win32_view(peer);
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (!w || !w->hwnd || !_crb_view_is_visible(peer)) return;
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, -v->x, -v->y);
    _cr_win32_view_paint(v, c, NSMakeRect(v->x, v->y, v->width, v->height));
    CGContextRestoreGState(c);
    _cr_win32_native_paint_picture(v, c);
}

/* --- Focus --- */

void _crb_view_grab_focus(CRViewPeer peer) {
    _CRWin32View *v = [_cr_win32_view(peer) focusTarget];
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (!w) return;
    _cr_win32_window_set_focus(w, v);
    _cr_win32_focused_by_program(v);
}

/* (Tab asks each peer when it is pressed) */
void _crb_view_update_tab_stop(CRViewPeer peer, void *view) {
    (void)peer;
    (void)view;
}

void _crb_view_drop_focus(CRViewPeer peer) {
    _CRWin32Window *w = _cr_win32_view_window(_cr_win32_view(peer));
    if (w && w->focus && _crb_view_contains(peer, (__bridge CRViewPeer)w->focus)) _cr_win32_window_set_focus(w, nil);
}

/* --- Points --- */

BOOL _crb_view_translate_point(CRViewPeer from, CRViewPeer to, double x, double y, double *outX, double *outY) {
    int fx, fy, tx, ty;
    if (_cr_win32_view_origin(_cr_win32_view(from), &fx, &fy) != _cr_win32_view_origin(_cr_win32_view(to), &tx, &ty)) {
        return NO;
    }
    *outX = x + fx - tx;
    *outY = y + fy - ty;
    return YES;
}

BOOL _crb_view_contains(CRViewPeer peer, CRViewPeer other) {
    for (_CRWin32View *v = _cr_win32_view(other); v; v = v->parent) {
        if (v == _cr_win32_view(peer)) return YES;
    }
    return NO;
}

NSWindow *_crb_view_window(CRViewPeer peer) {
    _CRWin32Window *w = _cr_win32_view_window(_cr_win32_view(peer));
    return w && w->nsWindow ? (__bridge NSWindow *)w->nsWindow : nil;
}

/* --- Appearance of a peer (backend/_crb_container.h; _crb_view_kind_name of _crb_control.h) --- */

void _crb_view_set_clips(CRViewPeer peer) {
    _cr_win32_view(peer)->clips = YES;
}

void _crb_view_set_expands(CRViewPeer peer) {
    _cr_win32_view(peer)->expands = YES;
    _cr_win32_schedule_layout(_cr_win32_view(peer));
}

/* --- What the toolbar asks of its items (backend/_crb_toolbar.h) --- */

/* The toolbar view places its items itself: whether one stretches is only remembered, as for any peer */
void _crb_toolbar_set_expands(CRViewPeer peer, BOOL horizontally) {
    _cr_win32_view(peer)->expands = horizontally;
}

/* The system's sidebar button is a one segment control like the other buttons of a toolbar, with a picture of its own
   (NSToolbar.m): Windows has no look of its own for it */
void _crb_toolbar_style_sidebar_toggle(CRViewPeer peer) {
    (void)peer;
}

/* A native control has a tool tip of its own (the pointer over it is its window's); a view without a window shows
   it through the window's tool tip, which follows the pointer (CRInput.m) */
void _crb_view_set_tooltip(CRViewPeer peer, NSString *toolTip) {
    _CRWin32View *v = _cr_win32_view(peer);
    v->toolTip = toolTip.length > 0 ? [toolTip copy] : nil;
    if (v->hwnd) _cr_win32_native_tip_changed(v);
}

void _crb_view_set_cursor(CRViewPeer peer, const char *name) {
    _cr_win32_view(peer)->cursorName = name ? [NSString stringWithUTF8String:name] : nil;
}

/* A press is hit tested from the content view (-[NSSplitView hitTest:] takes the margin of a divider): nothing to do */
void _crb_split_view_grab_dividers(CRViewPeer peer, void *splitView) {
    (void)peer; (void)splitView;
}

void _crb_split_view_show_pane(CRViewPeer pane, BOOL visible) {
    _CRWin32View *v = _cr_win32_view(pane);
    if (v->paneHidden == !visible) return;
    v->paneHidden = !visible;
    _cr_win32_schedule_layout(v);
    _cr_win32_view_moved(v);
}

void _crb_split_view_slide_pane(CRViewPeer peer, CRViewPeer pane) {
    _CRWin32Window *w = _cr_win32_view_window(_cr_win32_view(peer));
    if (!w) return;
    w->slidingPane = _cr_win32_view(pane);
    _cr_win32_window_schedule_layout(w);
}

/* (-_crb_view_place only keeps the place: the views in a pane would have their old sizes until the next layout of the
   window) */
void _crb_split_view_layout_panes(CRViewPeer peer) {
    for (_CRWin32View *pane in [_cr_win32_view(peer)->children copy]) _cr_win32_view_layout(pane);
}

NSString *_crb_view_kind_name(CRViewPeer peer) {
    return [NSString stringWithUTF8String:class_getName(object_getClass(_cr_win32_view(peer)))];
}

/* --- Layout --- */

BOOL _crb_view_hosts_subviews(CRViewPeer peer) {
    return peer && _cr_win32_view(peer)->hostsSubviews;
}

BOOL _crb_view_has_custom_layout(CRViewPeer peer) {
    return _crb_view_hosts_subviews(peer) && _cr_win32_view(peer)->customLayout;
}

CRViewPeer _crb_view_parent(CRViewPeer peer) {
    return (__bridge CRViewPeer)_cr_win32_view(peer)->parent;
}

BOOL _crb_view_is_scrolled_content(CRViewPeer peer) {
    return _cr_win32_view(peer)->scrolledContent;
}

void _crb_view_measure(CRViewPeer peer, BOOL vertical, int forSize, int *minimum, int *natural) {
    _CRWin32View *v = _cr_win32_view(peer);
    int min = 0, nat = 0;
    if (v->visible) {
        _cr_measure_peer(v, vertical, forSize, &min, &nat);
        int request = vertical ? v->requestHeight : v->requestWidth;
        if (request > min) min = request;
        if (nat < min) nat = min;
    }
    if (minimum) *minimum = min;
    if (natural) *natural = nat;
}

void _crb_view_measure_baseline(CRViewPeer peer, int *natural, int *baseline) {
    int minimum = 0, nat = 0;
    _crb_view_measure(peer, YES, -1, &minimum, &nat);
    *natural = nat;
    *baseline = nat > 0 ? [_cr_win32_view(peer) baselineForNaturalHeight:nat] : -1;
}

void _crb_view_preferred_size(CRViewPeer peer, int *minWidth, int *minHeight, int *natWidth, int *natHeight) {
    _crb_view_measure(peer, NO, -1, minWidth, natWidth);
    _crb_view_measure(peer, YES, _crb_view_height_depends_on_width(peer) ? *natWidth : -1, minHeight, natHeight);
}

BOOL _crb_view_height_depends_on_width(CRViewPeer peer) {
    return [_cr_win32_view(peer) heightDependsOnWidth];
}

void _crb_view_set_size_request(CRViewPeer peer, int width, int height) {
    _CRWin32View *v = _cr_win32_view(peer);
    if (v->requestWidth == width && v->requestHeight == height) return;
    v->requestWidth = width;
    v->requestHeight = height;
    _cr_win32_schedule_layout(v);
}

void _crb_view_place(CRViewPeer peer, int x, int y, int width, int height) {
    _CRWin32View *v = _cr_win32_view(peer);
    if (!v->visible || (v->x == x && v->y == y && v->width == width && v->height == height)) return;
    v->x = x;
    v->y = y;
    v->width = width;
    v->height = height;
    /* (a layout of the window ends with that) */
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (!w || w->inLayout) return;
    _cr_win32_view_moved(v);
    _cr_invalidate_native(v);
}

void _crb_view_was_placed(CRViewPeer peer) {
    _CRWin32View *v = _cr_win32_view(peer);
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (!w || !w->hwnd || w->inLayout || !v->parent) return; /* (a layout of the window ends with that) */
    int left, top;
    _cr_win32_view_origin(v->parent, &left, &top);
    _cr_win32_view_sync_native(v, _cr_win32_window_scale(w), left, top, _cr_win32_view_shows(v->parent));
}

void _crb_view_queue_layout(CRViewPeer peer) {
    _cr_win32_schedule_layout(_cr_win32_view(peer));
}

#endif /* _WIN32 */
