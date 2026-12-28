/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What of a window has to be painted again. The back buffer of a window keeps what was painted last. Every peer knows
 * where it is in that picture (_CRWin32Painted), and the window has a list of the places which are not right any more
 * (`dirty`). What changes the look of a peer adds its place (_cr_win32_view_repaint). What changes places does not
 * have to: after a layout, and before a paint, the tree is compared with what the peers know, and both the old and the
 * new place of whatever is different are added (_cr_win32_window_follow).
 *
 * So this is always true: outside of the dirty places the back buffer is what a paint of the whole window would make of
 * it, with every peer where it knows it to be. A paint (CRWindow.m) clips to the dirty places, which are whole pixels,
 * and paints all that shows there, from the back to the front.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>

/* --- Lists of places --- */

static int64_t _cr_area(const RECT *r) {
    return (int64_t)(r->right - r->left) * (r->bottom - r->top);
}

static BOOL _cr_contains(const RECT *outer, const RECT *inner) {
    return inner->left >= outer->left && inner->top >= outer->top && inner->right <= outer->right &&
           inner->bottom <= outer->bottom;
}

static RECT _cr_union(const RECT *a, const RECT *b) {
    RECT r = { MIN(a->left, b->left), MIN(a->top, b->top), MAX(a->right, b->right), MAX(a->bottom, b->bottom) };
    return r;
}

/* Takes the place at the index out of the list and makes r contain it */
static void _cr_places_join(_CRWin32Places *places, int index, RECT *r) {
    *r = _cr_union(r, &places->rects[index]);
    places->rects[index] = places->rects[--places->count];
}

/* The rectangles of the list may overlap (what is in two of them is painted twice), but one is not inside of another.
   Two of which one around both is hardly larger than both become that one, and so do the best two of too many. */
void _cr_win32_places_add(_CRWin32Places *places, RECT r) {
    if (r.right <= r.left || r.bottom <= r.top) return;
    for (int i = 0; i < places->count; i++) {
        const RECT *other = &places->rects[i];
        if (_cr_contains(other, &r)) return;
        RECT both = _cr_union(&r, other);
        if (_cr_area(&both) * 4 > (_cr_area(&r) + _cr_area(other)) * 5) continue;
        _cr_places_join(places, i, &r);
        i = -1; /* (the larger one may take others in) */
    }
    while (places->count == CR_PLACES_COUNT) {
        int best = 0;
        int64_t least = INT64_MAX;
        for (int i = 0; i < places->count; i++) {
            RECT both = _cr_union(&r, &places->rects[i]);
            int64_t more = _cr_area(&both) - _cr_area(&places->rects[i]);
            if (more < least) {
                least = more;
                best = i;
            }
        }
        _cr_places_join(places, best, &r);
        for (int i = places->count - 1; i >= 0; i--) {
            if (_cr_contains(&r, &places->rects[i])) places->rects[i] = places->rects[--places->count];
        }
    }
    places->rects[places->count++] = r;
}

BOOL _cr_win32_places_touch(const _CRWin32Places *places, const RECT *r) {
    RECT common;
    for (int i = 0; i < places->count; i++) {
        if (IntersectRect(&common, &places->rects[i], r)) return YES;
    }
    return NO;
}

/* --- The dirty places of a window --- */

void _cr_win32_window_invalidate(_CRWin32Window *w) {
    if (!w->hwnd) return;
    if (w->layered) {
        if (!w->renderPosted) w->renderPosted = PostMessageW(w->hwnd, CR_WM_RENDER, 0, 0) != 0;
    } else if (w->painting && w->back) {
        RECT all = { 0, 0, (LONG)CGImageGetWidth(w->back), (LONG)CGImageGetHeight(w->back) };
        _cr_win32_window_add_dirty(w, all);
    } else {
        w->allDirty = YES;
        InvalidateRect(w->hwnd, NULL, FALSE);
    }
}

void _cr_win32_window_add_dirty(_CRWin32Window *w, RECT r) {
    if (!w->hwnd) return;
    if (w->layered || !w->back || w->allDirty) { /* (the system is told again: a paint may have failed since) */
        _cr_win32_window_invalidate(w);
        return;
    }
    RECT all = { 0, 0, (LONG)CGImageGetWidth(w->back), (LONG)CGImageGetHeight(w->back) };
    if (!IntersectRect(&r, &r, &all)) return;
    if (w->painting) {
        /* A view which asks for a paint while it is painted would be painted for ever. What is being painted now is
           painted again with the next paint, which nothing asks for here. */
        for (int i = 0; i < w->paintedPlaces.count; i++) {
            if (!_cr_contains(&w->paintedPlaces.rects[i], &r)) continue;
            _cr_win32_places_add(&w->late, r);
            return;
        }
    }
    _cr_win32_places_add(&w->dirty, r);
    InvalidateRect(w->hwnd, &r, FALSE);
}

/* The pixels which a rectangle in points of the window touches */
static RECT _cr_pixels_touched(_CRWin32Window *w, NSRect r) {
    double scale = _cr_win32_window_scale(w);
    RECT pixels = { (LONG)floor(NSMinX(r) * scale), (LONG)floor(NSMinY(r) * scale), (LONG)ceil(NSMaxX(r) * scale),
                    (LONG)ceil(NSMaxY(r) * scale) };
    return pixels;
}

static void _cr_add_dirty_points(_CRWin32Window *w, NSRect r) {
    if (!NSIsEmptyRect(r)) _cr_win32_window_add_dirty(w, _cr_pixels_touched(w, r));
}

/* --- Where the peers are in the picture --- */

/* How the place of a peer is compared */
typedef enum {
    CRFollowChanges, /* what is different is dirty */
    CRFollowAll,     /* everything is dirty, where it was and where it is */
    CRFollowNew      /* the same, but what the peer knows is of long ago: only where it is */
} CRFollow;

static NSRect _cr_common(NSRect a, NSRect b) {
    double left = MAX(NSMinX(a), NSMinX(b)), top = MAX(NSMinY(a), NSMinY(b));
    double right = MIN(NSMaxX(a), NSMaxX(b)), bottom = MIN(NSMaxY(a), NSMaxY(b));
    return right > left && bottom > top ? NSMakeRect(left, top, right - left, bottom - top) : NSZeroRect;
}

static BOOL _cr_peer_shows(_CRWin32View *v) {
    return v->visible && !v->paneHidden && v->opacity > 0 && v->width > 0 && v->height > 0;
}

/* The peer and what is in it are not in the picture any more */
static void _cr_forget(_CRWin32Window *w, _CRWin32View *v) {
    v->needsPaint = NO;
    _CRWin32Painted *p = &v->painted;
    if (p->window != w->serial) return;
    p->window = 0;
    _cr_add_dirty_points(w, p->shown);
    if (!p->below) return;
    for (_CRWin32View *child in v->children) _cr_forget(w, child);
}

/* (ox, oy): the origin of the parent in the window; clip: what the parent lets show of the peer */
static void _cr_follow(_CRWin32Window *w, _CRWin32View *v, int ox, int oy, NSRect clip, CRFollow how) {
    if (!_cr_peer_shows(v)) {
        _cr_forget(w, v);
        return;
    }
    if (v->needsPaint && how == CRFollowChanges) how = CRFollowAll;
    v->needsPaint = NO;
    _CRWin32Painted was = v->painted;
    BOOL known = was.window == w->serial;
    _CRWin32Painted now = { .window = w->serial, .x = ox + v->x, .y = oy + v->y, .width = v->width, .height = v->height,
                            .opacity = v->opacity, .clips = _cr_win32_view_clips_children(v) };
    NSRect bounds = NSMakeRect(now.x, now.y, now.width, now.height);
    now.outer = bounds;
    CGRect shadow;
    if (!now.clips && v->view && v->hostsSubviews &&
        _CRViewHasShadow((__bridge NSView *)v->view, v->width, v->height, &shadow)) {
        NSRect around = NSOffsetRect(NSRectFromCGRect(shadow), now.x, now.y);
        double left = MIN(NSMinX(bounds), NSMinX(around)), top = MIN(NSMinY(bounds), NSMinY(around));
        now.outer = NSMakeRect(left, top, MAX(NSMaxX(bounds), NSMaxX(around)) - left,
                               MAX(NSMaxY(bounds), NSMaxY(around)) - top);
    }
    now.shown = _cr_common(now.outer, clip);
    /* Nothing of what is in a peer which clips shows when the peer does not: it is left alone, and followed anew when the
       peer comes back into sight */
    now.below = !now.clips || !NSIsEmptyRect(now.shown);
    BOOL same = known && how == CRFollowChanges && was.x == now.x && was.y == now.y && was.width == now.width &&
                was.height == now.height && was.opacity == now.opacity && was.clips == now.clips &&
                NSEqualRects(was.outer, now.outer) && NSEqualRects(was.shown, now.shown);
    if (!same) {
        if (known && how != CRFollowNew) _cr_add_dirty_points(w, was.shown);
        _cr_add_dirty_points(w, now.shown);
    }
    v->painted = now;
    if (!now.below) {
        /* (what reached out of the peer before it clipped) */
        if (known && was.below && !was.clips && how != CRFollowNew) {
            for (_CRWin32View *child in v->children) _cr_forget(w, child);
        }
        return;
    }
    CRFollow below = how;
    if (known && !was.below) below = CRFollowNew;
    else if (how == CRFollowChanges && (!known || was.opacity != now.opacity || was.clips != now.clips)) below = CRFollowAll;
    NSRect inside = now.clips ? _cr_common(bounds, clip) : clip;
    for (_CRWin32View *child in v->children) _cr_follow(w, child, now.x, now.y, inside, below);
}

/* The origin of a peer in the window and what it lets show of what is in it; NO: nothing */
static BOOL _cr_inside_of(_CRWin32View *v, int *x, int *y, NSRect *clip) {
    if (!v->parent) {
        *x = *y = 0;
        *clip = NSMakeRect(-1e6, -1e6, 2e6, 2e6);
    } else if (!_cr_inside_of(v->parent, x, y, clip)) {
        return NO;
    }
    if (!_cr_peer_shows(v)) return NO;
    *x += v->x;
    *y += v->y;
    if (_cr_win32_view_clips_children(v)) *clip = _cr_common(*clip, NSMakeRect(*x, *y, v->width, v->height));
    return YES;
}

static void _cr_follow_from(_CRWin32Window *w, _CRWin32View *v, CRFollow how) {
    int x = 0, y = 0;
    NSRect clip = NSMakeRect(-1e6, -1e6, 2e6, 2e6);
    if (v->parent && !_cr_inside_of(v->parent, &x, &y, &clip)) _cr_forget(w, v);
    else _cr_follow(w, v, x, y, clip, how);
}

void _cr_win32_window_follow(_CRWin32Window *w) {
    if (!w->layered) _cr_follow_from(w, w->root, CRFollowChanges);
}

void _cr_win32_view_repaint(_CRWin32View *v) {
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (!w || !w->hwnd) return;
    if (w->layered) _cr_win32_window_invalidate(w);
    else if (w->inLayout) v->needsPaint = YES; /* (a layout ends with a look at all peers) */
    else if (w->allDirty) _cr_win32_window_invalidate(w);
    else _cr_follow_from(w, v, CRFollowAll);
}

void _cr_win32_view_repaint_part(_CRWin32View *v, NSRect part) {
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (!w || !w->hwnd) return;
    int x, y;
    NSRect clip;
    if (w->layered || w->inLayout || w->allDirty || !_cr_inside_of(v, &x, &y, &clip)) {
        _cr_win32_view_repaint(v);
        return;
    }
    /* (where the peer is now: if it was somewhere else, that is found before the paint) */
    clip = _cr_common(clip, NSMakeRect(x, y, v->width, v->height));
    _cr_add_dirty_points(w, _cr_common(clip, NSOffsetRect(part, x, y)));
}

void _cr_win32_view_moved(_CRWin32View *v) {
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (!w || !w->hwnd || w->inLayout) return;
    if (w->layered || w->allDirty) _cr_win32_window_invalidate(w);
    else _cr_follow_from(w, v, CRFollowChanges);
}

void _cr_win32_view_leaves(_CRWin32View *v) {
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (!w) return;
    if (w->layered) _cr_win32_window_invalidate(w);
    else _cr_forget(w, v);
}

/* --- Scrolling ---
   The content of a scroll view moves over what is behind it, and below what is over it. So the pixels of what shows can be
   moved with it only while what is behind has one colour, and what is over it is painted again in both places: where it is,
   and where its pixels were moved to. */

/* The whole pixels of what shows of the viewport in the picture; NO: there are none */
static BOOL _cr_viewport_pixels(_CRWin32Window *w, _CRWin32View *viewport, RECT *r) {
    if (viewport->painted.window != w->serial) return NO;
    double scale = _cr_win32_window_scale(w);
    NSRect shown = viewport->painted.shown;
    RECT all = { 0, 0, (LONG)CGImageGetWidth(w->back), (LONG)CGImageGetHeight(w->back) };
    RECT inner = { (LONG)ceil(NSMinX(shown) * scale), (LONG)ceil(NSMinY(shown) * scale),
                   (LONG)floor(NSMaxX(shown) * scale), (LONG)floor(NSMaxY(shown) * scale) };
    return IntersectRect(r, &inner, &all) != 0;
}

@implementation _CRWin32Viewport

/* What is behind the content has just been painted, in one of the places of this paint: is it still one colour? Only a look
   at all of it can find that it is one again. */
- (void)paintInContext:(CGContextRef)context {
    _CRWin32Window *w = _cr_win32_view_window(self);
    if (!w || w->layered || !w->paintContext || w->paintContext != context) return;
    RECT all, part;
    if (!_cr_viewport_pixels(w, self, &all)) {
        flat = NO;
        return;
    }
    if (!IntersectRect(&part, &all, &w->paintedPlace)) return;
    BOOL whole = EqualRect(&part, &all);
    if (!whole && !flat) return;
    size_t stride;
    const unsigned char *pixels = _cr_image_pixels(w->back, &stride);
    flat = NO;
    if (!pixels) return;
    uint32_t colour = behind;
    if (whole) colour = ((const uint32_t *)(const void *)(pixels + (size_t)part.top * stride))[part.left] & 0xFFFFFF;
    for (LONG line = part.top; line < part.bottom; line++) {
        const uint32_t *row = (const uint32_t *)(const void *)(pixels + (size_t)line * stride);
        for (LONG i = part.left; i < part.right; i++) {
            if ((row[i] & 0xFFFFFF) != colour) return;
        }
    }
    behind = colour;
    flat = YES;
}

@end

/* The part of `place` in the area is not right after the pixels of the area were moved either: where it was moved to */
static void _cr_add_moved(_CRWin32Places *places, const RECT *place, const RECT *area, int dx, int dy) {
    RECT r;
    if (!IntersectRect(&r, place, area)) return;
    OffsetRect(&r, dx, dy);
    if (IntersectRect(&r, &r, area)) _cr_win32_places_add(places, r);
}

/* A peer over the area, and what is in it, was moved with the pixels, but it stays where it is */
static void _cr_repaint_over(_CRWin32Window *w, _CRWin32View *v, const RECT *area, int dx, int dy) {
    if (v->painted.window != w->serial) return; /* (not in the picture: it is painted when it comes into it) */
    BOOL paints = YES;
    CGRect shadow;
    if ([v isMemberOfClass:[_CRWin32View class]]) {
        NSView *view = v->hostsSubviews ? (__bridge NSView *)v->view : nil;
        paints = view && (_CRViewNeedsDraw(view, v->hasDraw, v->width, v->height) ||
                          _CRViewHasShadow(view, v->width, v->height, &shadow));
    }
    if (paints && !NSIsEmptyRect(v->painted.shown)) {
        RECT place = _cr_pixels_touched(w, v->painted.shown), here;
        if (IntersectRect(&here, &place, area)) {
            _cr_win32_places_add(&w->dirty, here);
            _cr_add_moved(&w->dirty, &place, area, dx, dy);
        }
    }
    if (!v->painted.below) return;
    for (_CRWin32View *child in v->children) _cr_repaint_over(w, child, area, dx, dy);
}

/* What a peer knows of its place moves with its pixels */
static void _cr_move_known(_CRWin32Window *w, _CRWin32View *v, int dx, int dy, NSRect clip) {
    _CRWin32Painted *p = &v->painted;
    if (p->window != w->serial) return;
    p->x += dx;
    p->y += dy;
    p->outer = NSOffsetRect(p->outer, dx, dy);
    p->shown = _cr_common(p->outer, clip);
    if (!p->below) return;
    if (p->clips) {
        if (NSIsEmptyRect(p->shown)) {
            p->below = NO; /* (it is out of sight, with all that is in it) */
            return;
        }
        clip = _cr_common(clip, NSMakeRect(p->x, p->y, p->width, p->height));
    }
    for (_CRWin32View *child in v->children) _cr_move_known(w, child, dx, dy, clip);
}

/* Whether a peer around the content lets the pixels of the area be moved: it is where it was painted, is not faded, and
   neither its border nor its round corners reach into the area (in pixels) */
static BOOL _cr_lets_move(_CRWin32Window *w, _CRWin32View *v, int x, int y, const RECT *area) {
    const _CRWin32Painted *p = &v->painted;
    if (!_cr_peer_shows(v) || v->needsPaint || p->window != w->serial || !p->below || p->x != x || p->y != y ||
        p->width != v->width || p->height != v->height || p->opacity != 1 || v->opacity != 1 ||
        p->clips != _cr_win32_view_clips_children(v)) {
        return NO;
    }
    NSView *view = v->hostsSubviews ? (__bridge NSView *)v->view : nil;
    if (!view || !view.layer) return YES;
    double scale = _cr_win32_window_scale(w);
    double left = area->left / scale - x, top = area->top / scale - y;
    double right = v->width - (area->right / scale - x), bottom = v->height - (area->bottom / scale - y);
    double border = _CRViewHasBorder(view, v->width, v->height) ? view.layer.borderWidth : 0;
    if (border > 0 && (left < border || top < border || right < border || bottom < border)) return NO;
    CGFloat radius = 0;
    if (border > 0) radius = view.layer.cornerRadius;
    else if (!_CRViewLayerClipsSubviews(view, v->width, v->height, &radius)) radius = 0;
    return radius <= 0 || ((left >= radius || top >= radius) && (right >= radius || top >= radius) &&
                           (left >= radius || bottom >= radius) && (right >= radius || bottom >= radius));
}

/* The distance in whole pixels; NO: it is not one */
static BOOL _cr_whole_pixels(double points, double scale, int *pixels) {
    double exact = points * scale;
    *pixels = (int)floor(exact + 0.5);
    return fabs(exact - *pixels) < 1e-6;
}

static BOOL _cr_move_pixels(_CRWin32Window *w, _CRWin32Viewport *viewport, _CRWin32View *content) {
    if (w->layered || w->painting || w->inLayout || w->allDirty || !w->back || !viewport->flat) return NO;
    double scale = _cr_win32_window_scale(w);
    RECT client, area;
    GetClientRect(w->hwnd, &client);
    if (scale != w->backScale || CGImageGetWidth(w->back) != (size_t)client.right ||
        CGImageGetHeight(w->back) != (size_t)client.bottom || !_cr_viewport_pixels(w, viewport, &area)) {
        return NO;
    }
    if (content->painted.window != w->serial || !content->painted.below || !_cr_peer_shows(content)) return NO;
    int x, y;
    _cr_win32_view_origin(viewport, &x, &y);
    int moveX = x + content->x - content->painted.x, moveY = y + content->y - content->painted.y, dx, dy;
    if (!_cr_whole_pixels(moveX, scale, &dx) || !_cr_whole_pixels(moveY, scale, &dy)) return NO;
    int width = area.right - area.left, height = area.bottom - area.top;
    if ((!dx && !dy) || abs(dx) >= width || abs(dy) >= height) return NO;
    if (w->backLine >= 0 && w->backLine * scale < area.bottom && (w->backLine + 1) * scale > area.top) return NO;
    for (_CRWin32View *v = viewport; v; v = v->parent) {
        if (!_cr_lets_move(w, v, x, y, &area)) return NO;
        if (v->parent) {
            x -= v->x;
            y -= v->y;
        }
    }

    /* what was not right before is not right where it was moved to; and where it is it stays dirty, since what is behind
       the content may have changed there */
    _CRWin32Places before = w->dirty;
    for (int i = 0; i < before.count; i++) _cr_add_moved(&w->dirty, &before.rects[i], &area, dx, dy);
    before = w->late;
    for (int i = 0; i < before.count; i++) _cr_add_moved(&w->late, &before.rects[i], &area, dx, dy);
    /* what is over the content */
    for (_CRWin32View *v = viewport; v->parent; v = v->parent) {
        BOOL over = NO;
        for (_CRWin32View *other in v->parent->children) {
            if (over) _cr_repaint_over(w, other, &area, dx, dy);
            else over = other == v;
        }
    }

    size_t stride;
    unsigned char *pixels = _cr_image_pixels(w->back, &stride);
    size_t bytes = (size_t)(width - abs(dx)) * 4;
    LONG from = area.left + (dx < 0 ? -dx : 0), to = area.left + (dx > 0 ? dx : 0);
    for (int i = 0; i < height - abs(dy); i++) {
        /* (the rows in the order in which none is overwritten before it is moved) */
        LONG row = dy > 0 ? area.bottom - 1 - i : area.top + i;
        memmove(pixels + (size_t)row * stride + (size_t)to * 4, pixels + (size_t)(row - dy) * stride + (size_t)from * 4,
                bytes);
    }

    /* what came into sight */
    RECT strip = area;
    if (dy > 0) strip.bottom = area.top + dy;
    else strip.top = area.bottom + dy;
    if (dy) _cr_win32_places_add(&w->dirty, strip);
    strip = area;
    if (dx > 0) strip.right = area.left + dx;
    else strip.left = area.right + dx;
    if (dx) _cr_win32_places_add(&w->dirty, strip);
    /* the pixels which the edges of the viewport cut */
    RECT outer = _cr_pixels_touched(w, viewport->painted.shown), all = { 0, 0, client.right, client.bottom };
    IntersectRect(&outer, &outer, &all);
    RECT edges[] = { { outer.left, outer.top, outer.right, area.top },
                     { outer.left, area.bottom, outer.right, outer.bottom },
                     { outer.left, outer.top, area.left, outer.bottom },
                     { area.right, outer.top, outer.right, outer.bottom } };
    for (int i = 0; i < 4; i++) _cr_win32_places_add(&w->dirty, edges[i]);

    _cr_move_known(w, content, moveX, moveY, viewport->painted.shown);
    _cr_win32_places_add(&w->behindControls, outer);
    InvalidateRect(w->hwnd, &outer, FALSE);
    return YES;
}

void _cr_win32_viewport_scrolled(_CRWin32Viewport *viewport, _CRWin32View *content) {
    _CRWin32Window *w = _cr_win32_view_window(viewport);
    if (!w || !w->hwnd) return;
    _cr_move_pixels(w, viewport, content);
    _cr_win32_view_moved(content); /* (what did not move along, or everything) */
}

#endif /* _WIN32 */
