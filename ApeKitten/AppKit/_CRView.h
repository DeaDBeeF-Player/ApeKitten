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
    /* While a move is told of (_cr_tell_window_change): the view, and what is below it, is still in the window it comes
       from. Set only during the call which moves it, which keeps that window. */
    BOOL _windowIsBefore;
    __unsafe_unretained NSWindow *_windowBefore;
    /* The window which shows this view outside of its content view: that of a toolbar, and the content of a popover which
       is not in a window of its own */
    __weak NSWindow *_hostWindow;
    __weak NSMenuItem *_menuItem; /* whose view this is */
    BOOL _outOfWindow; /* a hidden toolbar: its peer is in the window, but the view and those in it are not */
    BOOL _keptInToolbar; /* the toolbar is built again: the view is not told of the moves meanwhile */
    BOOL _wantsLayer;
    BOOL _layerIsSet; /* _layer is one the program set, not the view's own (makeBackingLayer) */
    BOOL _clipsToBounds; /* without a layer, whose masksToBounds says it */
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
    BOOL _tracksPointer;   /* it is among the _CRTrackingViews */
    BOOL _trackingUpdated; /* -updateTrackingAreas was called, for the state below */
    NSRect _trackingStampFrame;
    NSRect _trackingStampVisible;
    __weak NSWindow *_trackingStampWindow;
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
/* For containers which keep the view outside of their subviews, or put it there themselves: tells the view and the views
   in it of the superview and the window */
- (void)_setSuperview:(NSView *)sv;
/* The same, for all moves (see NSView.m); subclasses override it to follow a change of the superview */
- (void)_moveToSuperview:(NSView *)sv leaves:(BOOL)leaves arrives:(BOOL)arrives;
/* The subview went to this index among the subviews (-addSubview:positioned:relativeTo:) */
- (void)_restackSubview:(NSView *)view atIndex:(NSUInteger)index;
/* The subview was hidden or shown */
- (void)_subviewHiddenDidChange:(NSView *)view;
- (void)_setWindow:(NSWindow *)win;
/* The window shows the view outside of its content view, or (nil) no longer; tells the view and those below it */
- (void)_setHostWindow:(NSWindow *)win;
/* The toolbar with the view, which was oldBar in the window win (nil: it was hidden), was built again without telling the
   view (_keptInToolbar): tells it when it is in another window now, or in none */
- (void)_toolbar:(NSView *)oldBar wasBuiltInWindow:(NSWindow *)win;
/* The views directly below this one: the subviews, and in a scroll view its clip views and its document, which are not
   among them */
- (NSArray<NSView *> *)_viewsBelow;
/* -beginDraggingSessionWithItems:event:source: with a block which runs once before the picture of the drag is made */
- (NSDraggingSession *)_beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items
                                                event:(NSEvent *)event
                                               source:(id<NSDraggingSource>)source
                                            willBegin:(void (^)(NSDraggingSession *session))willBegin;
- (void)_startDragForSession:(NSDraggingSession *)session source:(id<NSDraggingSource>)source
                       items:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event;
/* Gives a new peer of the view the view's tool tip */
- (void)_applyToolTipToPeer;
/* The opacity of the view's layer changed, the layer was hidden or shown, or the view has a new peer */
- (void)_layerOpacityChanged;
/* Makes the view's own layer if the view wants one and has none */
- (void)_makeWantedLayer;
/* The part of the view itself which its enclosing scroll view shows, in the view's coordinates (the bounds with none):
   what a paint needs of it. (-visibleRect can be more.) */
- (NSRect)_crShownRect;
/* A menu which is asked for by keyboard opens in this part of the view: what shows, without what lies over it */
- (NSRect)_crMenuArea;
/* Shows that menu below the rect (the view's coordinates) and returns when it has closed */
- (void)_crShowContextMenu:(NSMenu *)menu beside:(NSRect)rect;
@end

/* The view's controller, which takes part in the chain of actions with a nil target */
@interface NSScrollView (CRScrolling)
/* -[NSView scrollPoint:] of a view in the document (NSScrollView.m) */
- (void)_crScrollPoint:(NSPoint)point inView:(NSView *)view;
/* The scroll position changed for another reason than the program: the user scrolled (live scroll notifications) */
- (void)_crUserScrolled;
/* The height of the header which lies over the top of the document, a table (0: there is none). The document can be
   scrolled so far that its top is just below the header, so what shows then starts above the document. */
- (CGFloat)_tableHeaderHeight;
/* The table which is the document got another header, or none */
- (void)_tableHeaderChanged;
/* The document is a table with a header: its peer is not directly in the scrolled area */
- (BOOL)_holdsTable:(NSView *)view;
@end

/* What the header of a table is in, over the top of what shows of the table (NSScrollView.m) */
@interface _CRTableHeaderClipView : NSClipView
@end

@interface NSView (CRController)
- (NSViewController *)_owningController;
- (void)_setOwningController:(NSViewController *)controller;
@end

@interface NSView (CRCursorRects)
/* The cursor of the topmost cursor rect at a point in the superview's coordinates (as -hitTest:), or nil */
- (NSCursor *)_cursorAtPoint:(NSPoint)point;
/* That point in the view's own coordinates; NO if the view is hidden or the point is not inside it */
- (BOOL)_getLocalPoint:(NSPoint *)out fromSuperviewPoint:(NSPoint)point;
@end

@interface NSView (CRBacking)
/* The scale factor of the window the view is in, that of the main screen for a view without a window */
- (CGFloat)_backingScale;
@end

@interface NSView (CRPeerTree)
/* The deepest view, this one or a subview, whose peer is or contains the target; nil if none */
- (NSView *)_deepestViewContainingPeer:(CRViewPeer)target;
@end

/* --- Appearance of view controllers (NSViewAppearance.m) --- */

/* What was told as about to appear or disappear, to be told again when it has */
@interface _CRAppearanceChange : NSObject {
@public
    NSArray<NSViewController *> *controllers;
    BOOL appearing;
}
@end

@interface NSViewController (CRAppearance)
/* Each sends the callback if it follows from what was sent before, so that two which tell of the same do no harm */
- (void)_crWillAppear;
- (void)_crDidAppear;
- (void)_crWillDisappear;
- (void)_crDidDisappear;
/* The content of a popover which has appeared */
- (BOOL)_crIsPresentInPopover;
@end

@interface NSWindow (CRAppearance)
/* Whether the views in the window can be seen: it is shown and not minimized */
- (BOOL)_crViewsAreShown;
/* NO for the window of a popover, whose content NSPopover tells of */
- (BOOL)_crTellsControllers;
@end

/* Whether the view does not show in its superview: it is hidden or a collapsed pane */
extern BOOL _CRViewHidesInSuperview(NSView *view);
/* Whether the view can be seen */
extern BOOL _CRViewIsShown(NSView *view);
/* Before a change after which the view can (shown) or cannot be seen: sends viewWillAppear or viewWillDisappear to the
   controllers in it. nil: nothing changes. */
extern _CRAppearanceChange *_CRViewShownWillChange(NSView *view, BOOL shown);
/* The same without asking whether the view can be seen now; view may be nil */
extern _CRAppearanceChange *_CRViewSubtreeChange(NSView *view, BOOL appearing);
/* After the change */
extern void _CRViewShownDidChange(_CRAppearanceChange *change, BOOL innerFirst);
extern void _CRViewShownDidChangeLater(_CRAppearanceChange *change);

/* A view (a pane of a window, the content view) is going out of its window:the first responder and the focus leave it
   first */
extern void _CRViewDropFocus(NSWindow *window, NSView *view);

/* A view went into `superview`: inside a row of a table whose background has a style (a selected row), the view and the
   views in it hear the style, as in AppKit (NSTableView.m) */
extern void _CRTableRowTellAddedView(NSView *superview, NSView *view);

/* Whether a click gives the view the focus by itself */
extern BOOL _CRViewAcceptsFocusByItself(NSView *view);
/* The same while a primary click is on its way to the view (the point is in the window): the view is asked with the click
   as -[NSApp currentEvent], as in AppKit, so that it can take the focus by keyboard and refuse it from the mouse */
extern BOOL _CRViewTakesFocusByClick(NSView *view, NSInteger clickCount, NSEventModifierFlags flags, NSPoint point);
/* A button (of any kind), popup button, segmented control, slider or color well: a click on it leaves the focus where it
   is (unless _CRViewAcceptsFocusByItself), Tab stops at it while it is enabled... */
extern BOOL _CRViewIsPushControl(NSView *view);
/* ...except at one which refuses the first responder, and at one in a toolbar */
extern BOOL _CRViewIsKeptFromTab(NSView *view);
/* Whether the control changes with this key (an arrow key, Home, End, Page Up, Page Down) while it has the focus */
extern BOOL _CRViewUsesArrowKey(NSView *view, CRKey key);
/* Whether Tab stops at a plain view: its class says it accepts the first responder (an NSView does not unless a
   subclass does) */
extern BOOL _CRViewIsTabStop(NSView *view);
/* The order in which Tab goes through the views of one superview, from their rectangles (y pointing down, all in the same
   coordinates): the indexes of the rectangles are written to `order`, which has room for `count` */
extern void _CRKeyViewOrder(const NSRect *rects, NSUInteger count, NSUInteger *order);
/* Whether the view can be the first responder a window chooses when it is first shown */
extern BOOL _CRViewIsKeyViewCandidate(NSView *view);

/* What the source of a drag allows for a context */
extern NSDragOperation _CRDragSourceMask(id source, NSDraggingSession *session, NSDraggingContext context);

/* What the session of a drag keeps for the view which begins it (NSDragging.m) */
@interface NSDraggingSession (CRSession)
/* The dragging items of the session (for -enumerateDraggingItems...) */
- (void)_crSetItems:(NSArray<NSDraggingItem *> *)items;
/* A block which runs once, when the drag has been set up and before its picture is made: where the source is told
   that the session will begin, and can still change the pictures of the items */
- (void)_crSetWillBegin:(void (^)(void))block;
- (void)_crRunWillBegin;
@end

/* --- The picture of a drag (_CRDragImage.m) --- */

/* A picture of the part rect (in its coordinates) of the view and what is in it (a row of a table), nil when empty */
extern NSImage *_CRViewSnapshotImage(NSView *view, NSRect rect);
/* The pictures of the dragging items together, seen through, with the number of items when there are several. *origin
   is the top left corner of the result in the coordinates of the view. nil when no item has a picture. */
extern NSImage *_CRDragPicture(NSView *view, NSArray<NSDraggingItem *> *items, NSPoint *origin);
/* Where the pointer is on that picture (in points from its top left), the middle when the event is not on it */
extern NSPoint _CRDragPictureHotspot(NSView *view, NSEvent *event, NSPoint origin, NSSize size);

/* --- Painting of the peer of a view. view may be nil. --- */

/* Whether the view paints anything of its own (a drawRect: or a layer) at this size */
extern BOOL _CRViewNeedsDraw(NSView *view, BOOL hasDraw, int width, int height);
/* How much the view's layer lets show of the view and all that is in it, 0 (also for a hidden layer) to 1; 1 without a
   layer */
extern CGFloat _CRViewLayerOpacity(NSView *view);
/* Whether the view clips the subviews (clipsToBounds, masksToBounds of its layer) to its size, with corners of `radius` */
extern BOOL _CRViewLayerClipsSubviews(NSView *view, int width, int height, CGFloat *radius);
/* Clips c, which has its origin at the top left of the view, to that shape; does nothing if there is no layer which clips
   (for a backend which cuts off at the bounds itself, and needs this for the round corners) */
extern void _CRViewClipToLayer(NSView *view, CGContextRef c, int width, int height);
/* Paints the layer tree and drawRect: (under the sublayers) into c, which has its origin at the top left of the view, y
   pointing down. drawRect: is left out for a view with a layer which the program set. The subviews come after, painted by
   whoever walks the tree; that one also fades the view with them, clips them to the layer, and draws the shadow and the
   border. */
extern void _CRViewDraw(NSView *view, BOOL hasDraw, CGContextRef c, int width, int height);
/* The border of the view's layer, which as in AppKit lies over the subviews: whether there is one, and painting it into c,
   which is as for _CRViewDraw */
extern BOOL _CRViewHasBorder(NSView *view, int width, int height);
extern void _CRViewDrawBorder(NSView *view, CGContextRef c, int width, int height);
/* The shadow of the view's layer, which comes before _CRViewDraw and, as in AppKit, shows outside of the view, unless that
   clips: whether there is one, with what it covers (*rect, in the space of c, whole points), and painting it into c */
extern BOOL _CRViewHasShadow(NSView *view, int width, int height, CGRect *rect);
extern void _CRViewDrawShadow(NSView *view, CGContextRef c, int width, int height);

#endif /* APEKITTEN_CRVIEW_H */
