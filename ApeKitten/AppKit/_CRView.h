/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRView.h: the shared view code (NSView.m): the view tree, coordinates, hit testing, cursor rects, drawing order. No
 * toolkit header and no toolkit type here: what the code needs from the toolkit is in backend/_crb_view.h. The part the
 * layout code works with is in _CRViewLayout.h.
 */
#ifndef APEKITTEN_CRVIEW_H
#define APEKITTEN_CRVIEW_H

#import <AppKit/AppKit.h>
#import "_CRViewLayout.h"
#import "_CRDrawing.h"
#import "_CREvents.h"
#import "backend/_crb_view.h"

@interface NSView () {
@public
    CRViewPeer _peer; /* NULL for a view without one; _createPeer makes it */
    __weak NSWindow *_window;
    BOOL _wantsLayer;
    CALayer *_layer;
    NSArray<NSPasteboardType> *_registeredDraggedTypes;
    /* For a backend which makes its drags from offsets to the point of the press */
    double _dragStartX;
    double _dragStartY;
    double _lastDragOffsetX;
    double _lastDragOffsetY;
    /* The view controller whose view this is, for the responder chain of actions */
    __weak NSViewController *_owningController;
    NSMutableArray<NSTrackingArea *> *_trackingAreas;
    /* Cursor rects: the ones the view has now (_CRCursorRect, in the view's coordinates), and the state they were
       made for. They are made again, by calling -resetCursorRects, when they are invalidated or when the view's size
       or position, its window or whether it is hidden changed (checked when a pointer position asks for them). */
    NSMutableArray *_cursorRects;
    BOOL _cursorRectsValid;
    BOOL _cursorRectsBuilding;
    NSRect _cursorRectsStamp;
    BOOL _cursorRectsStampHidden;
    __weak NSWindow *_cursorRectsStampWindow;
}
/* The peer of a new view; subclasses which are controls make their own */
- (CRViewPeer)_createPeer;
- (void)_setSuperview:(NSView *)sv;
- (void)_setWindow:(NSWindow *)win;
- (void)_startDragForSession:(NSDraggingSession *)session source:(id<NSDraggingSource>)source
                       items:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event;
@end

/* The view's controller, which takes part in the chain of actions with a nil target */
@interface NSView (CRController)
- (NSViewController *)_owningController;
- (void)_setOwningController:(NSViewController *)controller;
@end

@interface NSView (CRCursorRects)
/* The cursor of the topmost cursor rect at a point in the superview's coordinates (as -hitTest:), or nil */
- (NSCursor *)_cursorAtPoint:(NSPoint)point;
@end

@interface NSView (CRBacking)
/* The scale factor of the window the view is in, that of the main screen for a view without a window */
- (CGFloat)_backingScale;
@end

@interface NSView (CRPeerTree)
/* The deepest view, this one or a subview, whose peer is or contains the target; nil if none */
- (NSView *)_deepestViewContainingPeer:(CRViewPeer)target;
@end

/* A view (a pane of a window, the content view) is going out of its window: the first responder and the focus leave it
   first */
extern void _CRViewDropFocus(NSWindow *window, NSView *view);

/* Whether a click or Tab gives the view the focus by itself */
extern BOOL _CRViewAcceptsFocusByItself(NSView *view);
/* Whether Tab stops at a plain view: its class says it accepts the first responder (an NSView does not unless a
   subclass does) */
extern BOOL _CRViewIsTabStop(NSView *view);
/* Whether the view can be the first responder a window chooses when it is first shown */
extern BOOL _CRViewIsKeyViewCandidate(NSView *view);

/* What the source of a drag allows for a context */
extern NSDragOperation _CRDragSourceMask(id source, NSDraggingSession *session, NSDraggingContext context);

/* --- Painting of the peer of a view. view may be nil. --- */

/* Whether the view paints anything of its own (a drawRect: or a layer) at this size */
extern BOOL _CRViewNeedsDraw(NSView *view, BOOL hasDraw, int width, int height);
/* Paints the layer tree, then drawRect:, into c, which has its origin at the top left of the view, y pointing down.
   The subviews come after, painted by whoever walks the tree. */
extern void _CRViewDraw(NSView *view, BOOL hasDraw, CGContextRef c, int width, int height);

#endif /* APEKITTEN_CRVIEW_H */
