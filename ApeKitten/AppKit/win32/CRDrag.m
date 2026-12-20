/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Drag and drop on Windows, with AppKit's behaviour over OLE (CRDragOLE.cpp).
 *
 * Destination. Every window is a drop target of the system, which covers the native controls in it. The view under the
 * pointer, or the nearest one around it, which has registered one of the types of the drag is told of it:
 * draggingEntered:, draggingUpdated:, draggingExited:, prepareForDragOperation:, performDragOperation:,
 * concludeDragOperation:, draggingEnded:. A scroll view scrolls when the drag is near its top or bottom.
 *
 * Source. -beginDraggingSessionWithItems:event:source: takes the press (the view gets no mouseUp:) and starts the drag
 * from the message loop, after the event handler which asked for it has returned, as AppKit's session does. The loop of
 * the system (DoDragDrop) runs then until the drop.
 *
 * The keys: Alt or Control copy, Shift or the Windows key is AppKit's Command (generic: move). Files and text which
 * leave the program are offered for copying (or linking) only, so that no program can move the user's files away, and
 * what another program drags in is never answered with a move, which would have it delete the original.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "_cr_win32_drag.h"
#import "../_CRView.h"
#import "../backend/_crb_events.h"
#import "../backend/_crb_view.h"
#include <ole2.h>
#include <stdlib.h>
#undef interface /* (COM's, which would take @interface) */

#define CR_WM_START_DRAG (WM_APP + 40)
#define CR_DRAG_IMAGE_CLASS L"ApeKittenDragImage"
#define CR_AUTOSCROLL_MARGIN 20 /* points */
#define CR_AUTOSCROLL_STEP 12
#define CR_AUTOSCROLL_INTERVAL 50 /* ms */

/* The scroll view's peer (CRContainer.m) */
@protocol _CRWin32DragScrolling
- (BOOL)scrollByY:(double)dy;
@end

/* --- The drag which this program has started --- */

@interface _CRDragSourceState : NSObject {
@public
    NSDraggingSession *session;
    NSArray<NSDraggingItem *> *items;
    id source;
    NSView *view;
    HWND window;
    void *data;                /* the IDataObject */
    NSDragOperation within;    /* what the source allows within the program */
    BOOL outbound;             /* files or text are offered to other programs */
    uint32_t allowed;          /* DROPEFFECT_* */
    NSDragOperation dropped;   /* what a view of this program answered to the drop */
    NSDragOperation over;      /* what a view of this program answers now */
    BOOL overOwn;              /* the pointer is over a window of this program */
    HWND image;                /* the picture which follows the pointer */
    POINT hot;                 /* the pointer in the picture */
}
@end

@implementation _CRDragSourceState
@end

static _CRDragSourceState *g_source;

/* --- The drag which is over a window of this program --- */

@interface _CRDropState : NSObject {
@public
    void *hwnd;
    NSView *target; /* the view which has had draggingEntered: */
    NSDraggingSession *info;
    BOOL internal;
    NSDragOperation operation; /* what the view answered the last time, within what the source allows */
    uint32_t effect;
    POINT point;
    uint32_t keys;
    BOOL asked; /* point and keys are those of the last question */
    DWORD scrolled;
}
@end

@implementation _CRDropState
@end

static _CRDropState *g_drop;
static BOOL g_dragKeys;
static NSUInteger g_dragFlags;

BOOL _cr_win32_drag_modifiers(NSUInteger *flags) {
    if (g_dragKeys) *flags = g_dragFlags;
    return g_dragKeys;
}

static NSUInteger _cr_flags_of_keys(uint32_t keys) {
    NSUInteger flags = 0;
    if (keys & MK_SHIFT) flags |= NSEventModifierFlagShift;
    if (keys & MK_CONTROL) flags |= NSEventModifierFlagControl;
    if (keys & MK_ALT) flags |= NSEventModifierFlagOption;
    if (GetKeyState(VK_LWIN) < 0 || GetKeyState(VK_RWIN) < 0) flags |= NSEventModifierFlagCommand;
    return flags;
}

/* What the keys leave of the operations: none are held, all of them */
static NSDragOperation _cr_keys_mask(uint32_t keys) {
    NSUInteger flags = _cr_flags_of_keys(keys);
    if (flags & (NSEventModifierFlagOption | NSEventModifierFlagControl)) return NSDragOperationCopy;
    if (flags & (NSEventModifierFlagShift | NSEventModifierFlagCommand)) return NSDragOperationGeneric;
    return NSDragOperationEvery;
}

/* One operation of a mask which may hold several */
static NSDragOperation _cr_one_operation(NSDragOperation mask) {
    static const NSDragOperation order[] = { NSDragOperationMove, NSDragOperationCopy, NSDragOperationLink,
                                             NSDragOperationGeneric, NSDragOperationPrivate, NSDragOperationDelete };
    for (size_t i = 0; i < sizeof(order) / sizeof(order[0]); i++) {
        if (mask & order[i]) return order[i];
    }
    return NSDragOperationNone;
}

/* The effect which stands for an operation, within the allowed ones */
static uint32_t _cr_effect_of(NSDragOperation operation, BOOL internal, uint32_t allowed) {
    if (operation == NSDragOperationNone) return DROPEFFECT_NONE;
    uint32_t effect = DROPEFFECT_COPY;
    if (operation == NSDragOperationLink) effect = DROPEFFECT_LINK;
    /* never a move for another program's drag: it would delete the original */
    else if (internal && operation != NSDragOperationCopy) effect = DROPEFFECT_MOVE;
    if (!(effect & allowed)) effect = DROPEFFECT_COPY & allowed;
    return effect;
}

static NSDragOperation _cr_operation_of(uint32_t effect) {
    if (effect & DROPEFFECT_MOVE) return NSDragOperationMove;
    if (effect & DROPEFFECT_COPY) return NSDragOperationCopy;
    if (effect & DROPEFFECT_LINK) return NSDragOperationLink;
    return NSDragOperationNone;
}

/* --- The destination --- */

static BOOL _cr_view_takes(NSView *view, NSArray<NSPasteboardType> *offered) {
    NSArray<NSPasteboardType> *registered = view->_registeredDraggedTypes;
    if (!registered.count) return NO;
    if (![view respondsToSelector:@selector(draggingEntered:)] &&
        ![view respondsToSelector:@selector(draggingUpdated:)] &&
        ![view respondsToSelector:@selector(performDragOperation:)]) return NO;
    for (NSPasteboardType type in registered) {
        if ([offered containsObject:type]) return YES;
    }
    return NO;
}

static void _cr_drop_exit(_CRDropState *state) {
    NSView *view = state->target;
    state->target = nil;
    state->operation = NSDragOperationNone;
    state->effect = DROPEFFECT_NONE;
    state->asked = NO;
    if (view && [view respondsToSelector:@selector(draggingExited:)]) {
        [(id<NSDraggingDestination>)view draggingExited:state->info];
    }
}

@interface NSObject (CRDragAutoscroll)
- (BOOL)_autoscrollsDuringDrag;
@end

/* The scroll view around the view scrolls when the pointer is near its top or bottom */
static void _cr_autoscroll(_CRDropState *state, _CRWin32Window *w, POINT client) {
    DWORD now = GetTickCount();
    if (now - state->scrolled < CR_AUTOSCROLL_INTERVAL) return;
    /* a table scrolls itself while a drag is over it (the same code on every backend) */
    if ([state->target respondsToSelector:@selector(_autoscrollsDuringDrag)] &&
        [(id)state->target _autoscrollsDuringDrag]) {
        return;
    }
    CRViewPeer peer = [state->target _peer];
    _CRWin32View *v = peer ? _cr_win32_view(peer) : nil;
    while (v && ![v respondsToSelector:@selector(scrollByY:)]) v = v->parent;
    if (!v) return;
    int left, top;
    _cr_win32_view_origin(v, &left, &top);
    double y = client.y / _cr_win32_window_scale(w) - top;
    double step = y < CR_AUTOSCROLL_MARGIN ? -CR_AUTOSCROLL_STEP
                  : y > v->height - CR_AUTOSCROLL_MARGIN ? CR_AUTOSCROLL_STEP : 0;
    if (step == 0) return;
    state->scrolled = now;
    /* something else is under the pointer now */
    if ([(id<_CRWin32DragScrolling>)v scrollByY:step]) state->asked = NO;
}

/* Finds the view under the pointer and asks it what the drop would do. `dropping`: it is not asked again about a point
   and keys it has answered for. */
static uint32_t _cr_drop_update(_CRDropState *state, uint32_t keys, long x, long y, uint32_t allowed,
                                BOOL dropping) {
    keys &= MK_SHIFT | MK_CONTROL | MK_ALT; /* (the buttons are no concern here) */
    _CRWin32Window *w = (__bridge _CRWin32Window *)(void *)GetWindowLongPtrW(state->hwnd, GWLP_USERDATA);
    if (!w || !w->nsWindow || !w->root) return DROPEFFECT_NONE;
    NSWindow *window = (__bridge NSWindow *)w->nsWindow; /* kept alive while its views are asked */
    (void)window;
    if (w->modalBlocked || w->sheetBlocked) {
        _cr_drop_exit(state);
        return DROPEFFECT_NONE;
    }
    _cr_win32_window_layout_if_needed(w);
    POINT client = { x, y };
    ScreenToClient(state->hwnd, &client);
    g_dragKeys = YES;
    g_dragFlags = _cr_flags_of_keys(keys);

    NSDraggingSession *info = state->info;
    NSArray<NSPasteboardType> *offered = info.draggingPasteboard.types;
    NSView *view = _cr_win32_input_view_at(w, client.x, client.y, NULL);
    while (view && !_cr_view_takes(view, offered)) view = view.superview;

    NSDragOperation mask = NSDragOperationNone;
    if (state->internal && g_source) mask = g_source->within;
    else if (allowed & DROPEFFECT_COPY) mask = NSDragOperationCopy;
    else if (allowed & DROPEFFECT_LINK) mask = NSDragOperationLink;
    NSDragOperation held = _cr_keys_mask(keys);
    if (state->internal) mask &= held;

    info.draggingLocation = _cr_win32_input_window_point(w, client.x, client.y);
    info.draggingSourceOperationMask = mask;

    BOOL entered = view != state->target;
    if (entered) {
        _cr_drop_exit(state);
        state->target = view;
    } else if (view) {
        _cr_autoscroll(state, w, client);
    }
    NSDragOperation operation = entered ? NSDragOperationNone : state->operation;
    if (view) {
        id<NSDraggingDestination> destination = (id<NSDraggingDestination>)view;
        BOOL same = state->asked && state->point.x == x && state->point.y == y && state->keys == keys;
        BOOL periodic = !dropping && (![view respondsToSelector:@selector(wantsPeriodicDraggingUpdates)] ||
                                      [destination wantsPeriodicDraggingUpdates]);
        if (entered && [view respondsToSelector:@selector(draggingEntered:)]) {
            operation = [destination draggingEntered:info];
        } else if (entered || periodic || !same) {
            if ([view respondsToSelector:@selector(draggingUpdated:)]) operation = [destination draggingUpdated:info];
            else if (entered) operation = NSDragOperationNone;
        }
        /* what was answered, as far as the source and the keys allow it */
        if (operation != NSDragOperationNone) {
            operation = _cr_one_operation((operation & mask) ? (operation & mask) : mask);
        }
    }
    g_dragKeys = NO;
    state->point.x = x;
    state->point.y = y;
    state->keys = keys;
    state->asked = YES;
    state->operation = view ? operation : NSDragOperationNone;
    state->effect = _cr_effect_of(state->operation, state->internal, allowed);
    if (state->internal && g_source) {
        g_source->over = state->effect ? state->operation : NSDragOperationNone;
        g_source->overOwn = YES;
    }
    return state->effect;
}

static _CRDropState *_cr_drop_begin(void *hwnd, void *data) {
    _CRDropState *state = [[_CRDropState alloc] init];
    state->hwnd = hwnd;
    state->internal = g_source && g_source->data == data;
    state->info = [[NSDraggingSession alloc] init];
    if (state->internal) {
        state->info.draggingSource = g_source->source;
    } else {
        /* what another program drags: its formats as items of the drag pasteboard */
        uint32_t wanted[3];
        _cr_win32_known_formats(wanted);
        NSMutableDictionary<NSNumber *, NSData *> *formats = [NSMutableDictionary dictionary];
        _cr_ole_data_read(data, wanted, 3, _cr_win32_collect_format, (__bridge void *)formats);
        [state->info.draggingPasteboard _crSetItems:_cr_win32_decode_items(formats)];
    }
    return state;
}

static uint32_t _cr_drag_enter(void *hwnd, void *data, uint32_t keys, long x, long y, uint32_t allowed) {
    @autoreleasepool {
        if (g_drop) _cr_drop_exit(g_drop);
        _CRDropState *state = _cr_drop_begin(hwnd, data);
        g_drop = state;
        return _cr_drop_update(state, keys, x, y, allowed, NO);
    }
}

static uint32_t _cr_drag_over(void *hwnd, uint32_t keys, long x, long y, uint32_t allowed) {
    @autoreleasepool {
        _CRDropState *state = g_drop;
        return state && state->hwnd == hwnd ? _cr_drop_update(state, keys, x, y, allowed, NO) : DROPEFFECT_NONE;
    }
}

static void _cr_drag_leave(void *hwnd) {
    @autoreleasepool {
        _CRDropState *state = g_drop;
        if (!state || state->hwnd != hwnd) return;
        g_drop = nil;
        _cr_drop_exit(state);
        if (state->internal && g_source) {
            g_source->over = NSDragOperationNone;
            g_source->overOwn = NO;
        }
    }
}

static uint32_t _cr_drag_drop(void *hwnd, void *data, uint32_t keys, long x, long y, uint32_t allowed) {
    @autoreleasepool {
        _CRDropState *state = g_drop;
        if (!state || state->hwnd != hwnd) state = _cr_drop_begin(hwnd, data);
        g_drop = state;
        uint32_t effect = _cr_drop_update(state, keys, x, y, allowed, YES);
        g_drop = nil;
        NSView *view = state->target;
        if (!view || effect == DROPEFFECT_NONE) {
            _cr_drop_exit(state);
            return DROPEFFECT_NONE;
        }
        id<NSDraggingDestination> destination = (id<NSDraggingDestination>)view;
        NSDraggingSession *info = state->info;
        g_dragKeys = YES;
        g_dragFlags = _cr_flags_of_keys(keys);
        BOOL ok = ![view respondsToSelector:@selector(prepareForDragOperation:)] ||
                  [destination prepareForDragOperation:info];
        ok = ok && [view respondsToSelector:@selector(performDragOperation:)] &&
             [destination performDragOperation:info];
        if (ok && [view respondsToSelector:@selector(concludeDragOperation:)]) {
            [destination concludeDragOperation:info];
        }
        if ([view respondsToSelector:@selector(draggingEnded:)]) [destination draggingEnded:info];
        g_dragKeys = NO;
        if (state->internal && g_source) g_source->dropped = ok ? state->operation : NSDragOperationNone;
        return ok ? effect : DROPEFFECT_NONE;
    }
}

static const _CRDropCallbacks g_callbacks = { _cr_drag_enter, _cr_drag_over, _cr_drag_leave, _cr_drag_drop };

void _cr_win32_drag_register(void *hwnd) {
    _cr_ole_register(hwnd, &g_callbacks);
}

void _cr_win32_drag_revoke(void *hwnd) {
    _cr_ole_revoke(hwnd);
    if (g_drop && g_drop->hwnd == hwnd) g_drop = nil;
}

/* --- The picture of a drag --- */

/* The pictures of the items where their frames put them, seen through, with the number of items when one picture stands
   for several. *origin: its top left corner in the coordinates of the view. */
static NSImage *_cr_drag_picture(NSView *view, NSArray<NSDraggingItem *> *items, NSPoint *origin) {
    NSRect bounds = NSZeroRect;
    NSUInteger pictures = 0;
    NSMutableArray<NSDraggingItem *> *shown = [NSMutableArray array];
    for (NSDraggingItem *item in items) {
        if (![item.draggingContents isKindOfClass:[NSImage class]]) continue;
        NSRect frame = item.draggingFrame;
        if (frame.size.width <= 0 || frame.size.height <= 0) continue;
        NSRect both = frame;
        if (pictures) {
            CGFloat left = MIN(NSMinX(bounds), NSMinX(frame)), bottom = MIN(NSMinY(bounds), NSMinY(frame));
            CGFloat right = MAX(NSMaxX(bounds), NSMaxX(frame)), top = MAX(NSMaxY(bounds), NSMaxY(frame));
            both = NSMakeRect(left, bottom, right - left, top - bottom);
        }
        if (pictures && (both.size.height > 600 || both.size.width > 800)) continue; /* as many as fit */
        bounds = both;
        pictures++;
        [shown addObject:item];
    }
    if (!pictures) return nil;
    BOOL flipped = view.isFlipped;
    NSUInteger count = items.count;
    CGFloat badge = count > 1 ? 18 : 0;
    NSSize size = NSMakeSize(bounds.size.width + badge / 2, bounds.size.height + badge / 2);
    *origin = NSMakePoint(bounds.origin.x, flipped ? bounds.origin.y - badge / 2
                                                   : NSMaxY(bounds) + badge / 2);
    return [NSImage imageWithSize:size flipped:YES drawingHandler:^BOOL(NSRect target) {
        (void)target;
        for (NSDraggingItem *item in shown) {
            NSRect frame = item.draggingFrame;
            CGFloat top = flipped ? frame.origin.y - bounds.origin.y : NSMaxY(bounds) - NSMaxY(frame);
            [(NSImage *)item.draggingContents drawInRect:NSMakeRect(frame.origin.x - bounds.origin.x,
                                                                    top + badge / 2, frame.size.width,
                                                                    frame.size.height)
                                                fromRect:NSZeroRect
                                               operation:NSCompositingOperationSourceOver
                                                fraction:0.75
                                          respectFlipped:YES
                                                   hints:nil];
        }
        if (badge > 0) {
            NSString *text = [NSString stringWithFormat:@"%lu", (unsigned long)count];
            NSDictionary *attributes = @{ NSFontAttributeName : [NSFont boldSystemFontOfSize:11],
                                          NSForegroundColorAttributeName : [NSColor whiteColor] };
            NSSize textSize = [text sizeWithAttributes:attributes];
            CGFloat width = MAX(badge, textSize.width + 8);
            NSRect circle = NSMakeRect(size.width - width, 0, width, badge);
            [[NSColor systemRedColor] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:circle xRadius:badge / 2 yRadius:badge / 2] fill];
            [text drawAtPoint:NSMakePoint(NSMidX(circle) - textSize.width / 2, NSMidY(circle) - textSize.height / 2)
                withAttributes:attributes];
        }
        return YES;
    }];
}

static void _cr_drag_image_move(_CRDragSourceState *drag) {
    POINT p;
    if (!drag->image || !GetCursorPos(&p)) return;
    SetWindowPos(drag->image, HWND_TOPMOST, p.x - drag->hot.x, p.y - drag->hot.y, 0, 0,
                 SWP_NOSIZE | SWP_NOACTIVATE);
}

/* A window which the pointer goes through, with the picture of the drag */
static void _cr_drag_image_show(_CRDragSourceState *drag, _CRWin32Window *w, NSPoint press) {
    static ATOM atom;
    if (!atom) {
        WNDCLASSW cls = { 0 };
        cls.lpfnWndProc = DefWindowProcW;
        cls.hInstance = GetModuleHandleW(NULL);
        cls.lpszClassName = CR_DRAG_IMAGE_CLASS;
        atom = RegisterClassW(&cls);
    }
    NSPoint origin = NSZeroPoint;
    NSImage *picture = _cr_drag_picture(drag->view, drag->items, &origin);
    if (!picture || !atom) return;
    double scale = _cr_win32_window_scale(w);
    NSRect proposed = NSMakeRect(0, 0, picture.size.width, picture.size.height);
    CGImageRef image = [picture CGImageForProposedRect:&proposed context:nil hints:nil];
    if (!image) return;
    size_t stride;
    _cr_image_pixels(image, &stride);
    SIZE size = { (LONG)CGImageGetWidth(image), (LONG)CGImageGetHeight(image) };
    /* the pointer stays on the point of the picture which was pressed */
    NSPoint at = [drag->view convertPoint:press fromView:nil];
    double hotX = (at.x - origin.x) * scale;
    double hotY = (drag->view.isFlipped ? at.y - origin.y : origin.y - at.y) * scale;
    if (hotX < 0 || hotX > size.cx) hotX = size.cx / 2.0;
    if (hotY < 0 || hotY > size.cy) hotY = size.cy / 2.0;
    drag->hot.x = (LONG)hotX;
    drag->hot.y = (LONG)hotY;
    drag->image = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW |
                                      WS_EX_NOACTIVATE,
                                  CR_DRAG_IMAGE_CLASS, L"", WS_POPUP, 0, 0, size.cx, size.cy, NULL, NULL,
                                  GetModuleHandleW(NULL), NULL);
    if (!drag->image) return;
    HDC screen = GetDC(NULL);
    HDC memory = CreateCompatibleDC(screen);
    HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(image));
    POINT zero = { 0, 0 };
    BLENDFUNCTION blend = { AC_SRC_OVER, 0, 255, AC_SRC_ALPHA };
    UpdateLayeredWindow(drag->image, screen, NULL, &size, memory, &zero, 0, &blend, ULW_ALPHA);
    SelectObject(memory, old);
    DeleteDC(memory);
    ReleaseDC(NULL, screen);
    _cr_drag_image_move(drag);
    ShowWindow(drag->image, SW_SHOWNOACTIVATE);
}

/* --- The source --- */

/* The system calls this as the pointer moves: the picture follows, and a move within the program has the arrow, as in
   AppKit (the effects of OLE have no other cursor for it) */
static int _cr_drag_feedback(void *context, uint32_t effect) {
    _CRDragSourceState *drag = (__bridge _CRDragSourceState *)context;
    _cr_drag_image_move(drag);
    if (effect != DROPEFFECT_NONE && drag->overOwn && drag->over != NSDragOperationCopy &&
        drag->over != NSDragOperationLink && drag->over != NSDragOperationNone) {
        SetCursor(LoadCursorW(NULL, MAKEINTRESOURCEW(32512))); /* IDC_ARROW */
        return 1;
    }
    return 0;
}

static NSPoint _cr_pointer(void) {
    NSPoint point = NSZeroPoint;
    _crb_pointer_on_screen(&point);
    return point;
}

/* The drag, from here to its end */
static void _cr_drag_run(void) {
    _CRDragSourceState *drag = g_source;
    if (!drag) return;
    _CRWin32Window *w = IsWindow(drag->window)
        ? (__bridge _CRWin32Window *)(void *)GetWindowLongPtrW(drag->window, GWLP_USERDATA) : nil;
    uint32_t effect = DROPEFFECT_NONE;
    long result = DRAGDROP_S_CANCEL;
    if (w) {
        if ([drag->source respondsToSelector:@selector(draggingSession:willBeginAtPoint:)]) {
            [drag->source draggingSession:drag->session willBeginAtPoint:_cr_pointer()];
        }
        _cr_drag_image_show(drag, w, drag->session.draggingLocation);
        _CRDragSourceCallbacks callbacks = { _cr_drag_feedback, (__bridge void *)drag };
        result = _cr_ole_do_drag(drag->data, drag->allowed, &callbacks, &effect);
    }
    if (drag->image) DestroyWindow(drag->image);
    drag->image = NULL;
    if (g_drop && g_drop->internal) _cr_drag_leave(g_drop->hwnd);
    NSDragOperation operation = NSDragOperationNone;
    if (result == DRAGDROP_S_DROP && effect != DROPEFFECT_NONE) {
        operation = drag->dropped != NSDragOperationNone ? drag->dropped : _cr_operation_of(effect);
    }
    _cr_ole_data_release(drag->data);
    g_source = nil;
    if ([drag->source respondsToSelector:@selector(draggingSession:endedAtPoint:operation:)]) {
        [drag->source draggingSession:drag->session endedAtPoint:_cr_pointer() operation:operation];
    }
}

static LRESULT CALLBACK _cr_drag_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == CR_WM_START_DRAG) {
        @autoreleasepool {
            _cr_drag_run();
        }
        return 0;
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
}

/* Where the drag is started from: a window of its own, for the message */
static HWND _cr_drag_window(void) {
    static HWND window;
    if (!window) {
        WNDCLASSW cls = { 0 };
        cls.lpfnWndProc = _cr_drag_proc;
        cls.hInstance = GetModuleHandleW(NULL);
        cls.lpszClassName = L"ApeKittenDrag";
        RegisterClassW(&cls);
        window = CreateWindowExW(0, cls.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, cls.hInstance, NULL);
    }
    return window;
}

/* Every view of a window can be a destination: the window is the drop target and looks for those which registered */
void _crb_view_register_drag_types(CRViewPeer peer, void *view, NSArray *types) {
    (void)peer;
    (void)view;
    (void)types;
}

void _crb_view_unregister_drag_types(CRViewPeer peer) {
    (void)peer;
}

void _crb_view_begin_drag(NSView *view, NSDraggingSession *session, NSArray<NSDraggingItem *> *items, NSEvent *event,
                          id source) {
    if (g_source) return; /* one drag at a time */
    NSWindow *window = view.window;
    _CRWin32Window *w = window ? _cr_win32_window_peer(window) : nil;
    if (!w || !w->hwnd || !_cr_drag_window()) return;

    NSDragOperation within = _CRDragSourceMask(source, session, NSDraggingContextWithinApplication);
    NSDragOperation outside = _CRDragSourceMask(source, session, NSDraggingContextOutsideApplication);
    /* files and text leave the program only when the source allows copying or linking them */
    BOOL text = (outside & (NSDragOperationCopy | NSDragOperationGeneric | NSDragOperationLink)) != 0;
    BOOL files = (outside & (NSDragOperationCopy | NSDragOperationLink)) != 0;
    NSDictionary<NSNumber *, NSData *> *formats =
        _cr_win32_encode_items(session.draggingPasteboard._crItems, text, files);
    _CRClipData data[3];
    size_t count = 0;
    for (NSNumber *format in formats) {
        if (count == 3) break;
        data[count].format = format.unsignedIntValue;
        data[count].bytes = formats[format].bytes;
        data[count].length = formats[format].length;
        count++;
    }

    _CRDragSourceState *drag = [[_CRDragSourceState alloc] init];
    drag->session = session;
    drag->items = [items copy];
    drag->source = source;
    drag->view = view;
    drag->window = w->hwnd;
    drag->within = within;
    drag->outbound = formats[@(CF_HDROP)] != nil || formats[@(CF_UNICODETEXT)] != nil;
    if (drag->outbound) {
        /* what another program may do: no move */
        drag->allowed = DROPEFFECT_COPY | ((outside & NSDragOperationLink) ? DROPEFFECT_LINK : 0);
    } else {
        drag->allowed = DROPEFFECT_COPY | DROPEFFECT_MOVE | DROPEFFECT_LINK;
    }
    drag->data = _cr_ole_data_create(data, count);
    if (!drag->data) return;
    /* (without an event the point of the press is the session's location) */
    session.draggingLocation = event ? event.locationInWindow
                                     : (w->pressActive ? w->pressPoint : window.mouseLocationOutsideOfEventStream);
    session.draggingSourceOperationMask = within;
    g_source = drag;
    _cr_win32_input_take_press(w);
    PostMessageW(_cr_drag_window(), CR_WM_START_DRAG, 0, 0);
}

#endif /* _WIN32 */
