/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_INTERNAL_H
#define APEKITTEN_APPKIT_INTERNAL_H

#import <AppKit/AppKit.h>
#import "gtk/_cr_gtk.h"
#import "gtk/_cr_backend.h"

extern void _CRGraphicsContextPushCairo(void *cairoCtx, CGFloat height, BOOL flipped);
extern void _CRGraphicsContextPop(void);
extern NSString *_CRSystemFontFamily(void);
extern void _CRAppWindowOpened(void);
extern BOOL _CRAppWindowClosed(void);
/* A nested loop which waits for the user (a context menu) is registered while it runs, so that terminating
   the application quits it as well */
extern void _CRNestedLoopRegister(GMainLoop *loop);
extern void _CRNestedLoopUnregister(GMainLoop *loop);
/* Runs a nested loop which waits for the user (alert, panel, menu): registered while it runs, and SIGTERM/SIGINT
   terminate the application even when the program never calls -[NSApplication run] */
extern void _CRNestedLoopRun(GMainLoop *loop);
extern BOOL _CRApplicationIsTerminating(void);
extern GtkWidget *_CRMenuCreateMenuBarWidget(NSMenu *menu, GtkWidget *actionTargetWidget);
/* A GtkImage showing an NSImage, or NULL (pixelSize 0: the size of the picture) */
extern GtkWidget *_cr_image_widget_for_nsimage(NSImage *image, int pixelSize);
extern GtkWidget *_cr_trimmed_image_widget_for_nsimage(NSImage *image, int size, NSColor *tint);
extern GtkWidget *_CRToolbarCreateWidget(NSToolbar *toolbar, NSMutableArray *retainedItems);
extern void _CRDisconnectWidgetSignals(GtkWidget *widget, gpointer data);
extern void _CRDisconnectWidgetTreeSignals(GtkWidget *widget, gpointer data);

/* -[NSWorkspace activateFileViewerSelectingURLs:] (NSAppKitExtra.m): shows the items in the file manager.
   `call` asks the file manager for it (the D-Bus call org.freedesktop.FileManager1.ShowItems when nil) with the URIs of
   all the file URLs, and tells the reply block whether it worked, now or later; when it did not, `open` (the default
   handler when nil) gets the URI of the folder to open: the parent folder of the first item, or the item itself when it
   is a folder. Both blocks are injectable for the tests. */
extern void _CRWorkspaceShowItems(NSArray<NSURL *> *urls,
                                  void (^call)(NSArray<NSString *> *uris, void (^reply)(BOOL ok)),
                                  void (^open)(NSString *uri));
/* The production `call` of the above: the session bus, 2 second timeout, the reply on the main loop */
extern void _CRWorkspaceDBusShowItems(NSArray<NSString *> *uris, void (^reply)(BOOL ok));

/* The RTF parser of the About panel (AppKit.m): the plain text of an RTF document, and the ranges (in characters, that
   is Unicode code points, as GtkTextBuffer counts them) which are bold or italic, as NSValues of NSRange. */
extern NSString *_CRRTFParse(const uint8_t *bytes, NSUInteger len, NSArray<NSValue *> **boldRanges,
                             NSArray<NSValue *> **italicRanges);

/* What the items of a drag carry out to other programs (URIs, text) and the operations the source allows for a context:
   both backends build what the drag offers from them (NSView.m) */
extern void _CRDragOutboundData(NSArray<NSDraggingItem *> *items, NSArray<NSString *> **uris, NSString **text);
extern NSDragOperation _CRDragSourceMask(id source, NSDraggingSession *session, NSDraggingContext context);

#if CR_GTK == 4
/* What a GTK 4 drag offers for the items (NSView.m): the content provider and the actions of the GdkDrag; see there */
extern GdkContentProvider *_CRDragContentProvider(NSArray<NSDraggingItem *> *items, id source, NSDraggingSession *session,
                                                  GdkDragAction *actions, NSDragOperation *within, BOOL *restricted);
#endif

#if CR_GTK == 3
/* Drag and drop on GTK 3 (gtk3/CRInput.m, gtk3/CRDnd.m): the NSView under a point of the toplevel (hit tested, nil if
   none) and the point in window coordinates (Y up), asked by the drop site of the toplevel; and the start of the GTK
   drag of -beginDraggingSessionWithItems:event:source: (the items are already on the drag pasteboard). */
extern NSView *_cr_input_view_at(GtkWidget *toplevel, double x, double y);
extern NSPoint _cr_input_window_point(GtkWidget *toplevel, double x, double y);
extern void _cr_dnd_begin(NSView *view, NSDraggingSession *session, NSArray<NSDraggingItem *> *items, NSEvent *event,
                          id source);
/* The drag icon of the drag above: a copy of the image (hot spot hotX, hotY in its pixels) which GTK shows ptW x ptH
   points big at the device scale `scale` (gtk3/CRDnd.m; a function of its own for the tests). The caller releases it. */
extern cairo_surface_t *_cr_dnd_icon_copy(cairo_surface_t *icon, double hotX, double hotY, double ptW, double ptH,
                                          double scale);

/* Cell editing of tables on GTK 3 (NSWidgets.m, called by the router of gtk3/CRInput.m). A text field in a table cell
   is inert (the pointer goes through it to its row) until it is edited, so the router is the one that sees a click on
   it. Press: a press anywhere but on the cell which is being edited ends that edit (GTK 4: a click gesture of the
   toplevel); a press with the primary button on the text of a cell in a selected row prepares editing. Release: the
   prepared edit begins when the pointer has not moved. Key: Return on the list of a table whose row is selected edits
   the first cell of the row. Points are in toplevel coordinates. */
extern void _CRCellPointerPress(GtkWidget *toplevel, GtkWidget *deepest, guint button, GdkModifierType state, double x, double y);
extern void _CRCellPointerRelease(GtkWidget *toplevel, double x, double y);
extern BOOL _CRCellKeyPressed(GtkWidget *focus, guint keyval, GdkModifierType state);
#endif

/* Gives secondary clicks on a widget which belongs to the view, but has no view of its own (the rows of a table),
   to the view's -rightMouseDown: */
extern void _CRViewForwardSecondaryClicks(NSView *view, GtkWidget *widget);

/* Debugging aids, see docs/DEBUGGING.md */
extern void CRDebugDumpWidgetTrees(void);
extern void _CRDebugInstall(void);

@interface NSView () {
@public
    GtkWidget *_gtkWidget;
    NSRect _frame;
    int _maxRequestedWidth; /* from "width <= constant"; 0 when there is none. Toolbars read it. */
    int _requestedWidth;
    int _requestedHeight;
    __weak NSView *_superview;
    __weak NSWindow *_window;
    NSMutableArray<NSView *> *_subviews;
    BOOL _hidden;
    BOOL _wantsLayer;
    CALayer *_layer;
    NSArray<NSPasteboardType> *_registeredDraggedTypes;
#if CR_GTK == 4
    GtkDropTarget *_dropTarget; /* GTK 3: the window's toplevel is the drop site (gtk3/CRDnd.m), the view has none */
#endif
    double _dragStartX;
    double _dragStartY;
    double _lastDragOffsetX;
    double _lastDragOffsetY;
    /* Active Auto Layout constraints owned by this view */
    NSMutableArray<NSLayoutConstraint *> *_layoutConstraints;
    /* Content hugging & compression resistance priorities (AppKit defaults: 250 / 750) */
    NSLayoutPriority _huggingH;
    NSLayoutPriority _huggingV;
    NSLayoutPriority _compressionResistanceH;
    NSLayoutPriority _compressionResistanceV;
    /* Solved parent-relative frame from the enclosing Auto Layout root's Cassowary solve */
    BOOL _hasSolvedLayout;
    int _solvedX;
    int _solvedY;
    int _solvedW;
    int _solvedH;
    /* The frame the app asked for; the basis for autoresizing masks. _frame is the allocated one. */
    NSRect _designFrame;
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
- (GtkWidget *)_gtkWidget;
- (GtkWidget *)_createGtkWidget;
- (void)_applyRequestedSizeWidth:(int)w height:(int)h;
- (void)_requestedSizeWidth:(int *)outW height:(int *)outH;
- (void)_syncSizeConstraints;
- (void)_setSuperview:(NSView *)sv;
- (void)_setWindow:(NSWindow *)win;
- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH;
@end

/* Puts a control's font on its (possibly new) widget */
@interface NSControl (CRFont)
- (void)_applyFont;
@end

/* The view's controller, which takes part in the chain of actions with a nil target */
@interface NSView (CRController)
- (NSViewController *)_owningController;
- (void)_setOwningController:(NSViewController *)controller;
@end

/* Who answers an action with no target; contextView is the view a context menu was opened on, or nil */
extern id _CRTargetForAction(SEL action, NSView *contextView);

/* The Edit menu's actions (cut:, copy:, paste:, selectAll:, delete:, undo:, redo:) on the text widget of a text field or
   a text view (NSWidgets.m): whether they are available now, and doing them */
extern BOOL _CRIsEditAction(SEL action);
extern BOOL _CRValidateEditAction(GtkWidget *widget, SEL action);
extern void _CRPerformEditAction(GtkWidget *widget, SEL action);

/* A view which answers YES is left out when the views are searched for the target of an action no first responder
   answered (text fields and text views for the Edit actions: only the one which has the focus takes them) */
@interface NSObject (CRFallbackTarget)
- (BOOL)_crSkipAsFallbackTargetForAction:(SEL)action;
@end

/* Set by NSResponder's keyDown: when a key press reached the end of the responder chain without being taken. The
   key handler of an NSView's widget clears it before sending keyDown: and lets GTK run its default handling if set. */
extern BOOL g_cr_key_down_unhandled;
/* The same for a mouse down, a secondary mouse down or a scroll wheel event (NSResponder's mouseDown:, rightMouseDown:
   and scrollWheel: at the end of the chain): nobody in the chain took it. */
extern BOOL g_cr_mouse_unhandled;

/* Input to views and windows: the NSEvent builders and the dispatch bodies, implemented in NSView.m. The GTK 4
   callbacks of every view and the GTK 3 router of the toplevel (gtk3/CRInput.m) translate their events and call these.
   Points are window coordinates, Y up (the content view's origin), buttons the GDK numbers (1 primary, 2 middle, 3
   secondary). Those which return YES say that a responder took the event (it did not go to the end of the chain). */
extern NSEventModifierFlags _CRModifierFlagsFromGdk(GdkModifierType state);
extern NSEvent *_CRMakeKeyEvent(NSEventType type, guint keyval, guint keycode, GdkModifierType state);
extern BOOL _CRViewAcceptsFocusByItself(NSView *view);
extern void _CRViewApplyFocusPolicy(NSView *view, GtkWidget *widget);
extern void _CRGrabViewFocus(GtkWidget *widget);
extern BOOL _CRViewMouseDown(NSView *view, guint button, int nPress, NSEventModifierFlags flags, NSPoint point);
extern void _CRViewMouseUp(NSView *view, guint button, int nPress, NSEventModifierFlags flags, NSPoint point);
extern void _CRViewMouseDragged(NSView *view, NSEventModifierFlags flags, NSPoint point, double dx, double dy);
/* The same for any button (mouseDragged:, rightMouseDragged:, otherMouseDragged:) */
extern void _CRViewMouseDraggedButton(NSView *view, guint button, NSEventModifierFlags flags, NSPoint point, double dx, double dy);
/* The flag a modifier key changes, 0 for another key; the -flagsChanged: of the window's first responder when such a
   key goes down or up (press) */
extern NSEventModifierFlags _CRKeyModifierFlag(guint keyval);
extern void _CRWindowFlagsChanged(NSWindow *window, guint keyval, guint keycode, GdkModifierType state, BOOL press);
extern BOOL _CRRunLocalKeyMonitors(NSEvent *event);
extern void _CRViewMouseMoved(NSView *view, NSPoint point);
extern void _CRViewMouseEntered(NSView *view, NSPoint point);
extern void _CRViewMouseExited(NSView *view);
extern BOOL _CRViewScroll(NSView *view, double dx, double dy);
extern BOOL _CRViewKeyDown(NSView *view, guint keyval, guint keycode, GdkModifierType state);
extern void _CRViewKeyUp(NSView *view, guint keyval, guint keycode, GdkModifierType state);
/* The key equivalents, the Escape and Return buttons and the local key monitors of a window; focus is the widget which
   has the keyboard focus in it. YES: the key is used up. */
extern BOOL _CRWindowKeyPressed(NSWindow *window, GtkWidget *focus, guint keyval, guint keycode, GdkModifierType state);
/* A press on the window, which -sendEvent: sees first (point: the window's content, Y up). NO if a window subclass
   swallowed it (the GTK event is then to be claimed). */
extern BOOL _CRWindowSendMouseDown(NSWindow *window, guint button, int nPress, NSEventModifierFlags flags, NSPoint point);

/* A toolbar was shown or hidden: the windows that have it update */
extern void _CRWindowToolbarsChanged(void);

/* The window actions go to: the key one, or else the last one shown, or else the main window */
extern NSWindow *_CRActiveWindow(void);

/* The window which has this one as a sheet (attached or waiting), or nil */
extern NSWindow *_CRSheetParent(NSWindow *sheetWindow);

/* Last pointer position in window coordinates (updated by NSView input callbacks; offscreen when left) */
extern NSPoint _CRMouseLocation;

/* --- The pointer shape ---
   -[NSCursor set] says what the pointer looks like (_CRCursorSetSerial counts the calls). The input code of the backend
   asks for the shape on every motion: what a view set while the motion was handled, else what a widget asked for with
   _cr_gtk_set_cursor, else the cursor rect of the views under the pointer, else the default one. */
@interface NSCursor (CRInternal)
- (const char *)_cursorName; /* the GDK/CSS name, valid as long as the cursor (they are shared objects) */
@end
extern NSUInteger _CRCursorSetSerial;
extern const char *_CRCursorSetName(void);                 /* of the cursor set last, NULL if none was */
extern const char *_CRCursorVisibleName(const char *name); /* "none" while the pointer is hidden, else name */
extern void _CRCursorMouseMoved(void);                     /* the pointer moved: it is shown again */
/* Puts the shape on the window (GTK 3) or widget (GTK 4) the pointer is over, NULL for the default one. Implemented by
   the backend's input code (gtk3/CRInput.m, NSView.m). */
extern void _CRCursorApply(const char *name);

/* The event being handled, -[NSApplication currentEvent]: the dispatch functions above make their event current for
   the time of the handler and put the previous one back (handlers nest: a mouseDown: which tracks the pointer, a
   menu which runs its own loop). The event is kept alive by this slot. nil outside any handler. */
extern NSEvent *_CRCurrentEvent(void);
extern NSEvent *_CRSetCurrentEvent(NSEvent *event); /* returns the previous one */

/* Layout container behaviour, implemented in NSView.m */
@interface NSView (CRLayout)
- (void)_addConstraint:(NSLayoutConstraint *)constraint;
- (void)_removeConstraint:(NSLayoutConstraint *)constraint;
- (void)_invalidateAutoLayout;
- (void)_emitContainerConstraintsIntoSolver:(void *)ctx;
- (void)_layoutSubviewsWidth:(int)W height:(int)H;
- (void)_noteAllocatedWidth:(int)W height:(int)H;
- (NSRect)_autoresizedFrameForParentWidth:(int)W height:(int)H;
/* Mouse events carry window coordinates (Y up); these map from and to this view's widget (Y down) */
- (NSPoint)_windowPointFromGtkX:(double)x y:(double)y;
- (NSPoint)_gtkPointFromViewPoint:(NSPoint)p;
- (void)_setMaxRequestedWidth:(int)width;
- (int)_maxRequestedWidth;
/* Places this view in its parent (top left origin, in pixels) and allocates its widget */
- (void)_allocateInParentX:(int)x y:(int)y width:(int)w height:(int)h;
- (NSView *)_deepestViewContainingGtkWidget:(GtkWidget *)target;
@end

@interface NSView (CRCursorRects)
/* The cursor of the topmost cursor rect at a point in the superview's coordinates (as -hitTest:), or nil */
- (NSCursor *)_cursorAtPoint:(NSPoint)point;
@end

/* Tests: a scale which every screen and window without a scale of its own reports (0: the real one). Setting it tells
   nobody; -[NSWindow _setBackingScaleFactorOverride:] does. */
extern CGFloat _CRBackingScaleOverride;

@interface NSView (CRBacking)
/* The scale factor of the window the view is in, that of the main screen for a view without a window */
- (CGFloat)_backingScale;
@end

@interface NSScreen (CRInternal)
/* The screen (monitor) the window of the widget is on; the primary one for NULL or a window which is not shown yet */
+ (NSScreen *)_screenForGtkWidget:(GtkWidget *)widget;
@end

@interface NSWindow (CRInternal)
/* Tests: this window reports the scale (0: the real one) as if its monitor had it, and tells its views and observers
   of the change as when it moves to another monitor */
- (void)_setBackingScaleFactorOverride:(CGFloat)scale;
- (GtkWidget *)_gtkWindowWidget;
/* The pointer in window coordinates (the content view's origin, Y up); YES if it is over the window, NO if it is
   outside it or not known (the point is then still set when it is known) */
- (BOOL)_getPointerLocation:(NSPoint *)point;
/* The cursor of the topmost cursor rect of the views at a window point (the content view's origin, Y up), or nil */
- (NSCursor *)_cursorRectCursorAtPoint:(NSPoint)point;
@end

@interface NSTextField (CRCellEditing)
/* Starts editing a plain editable field in a table row; does nothing for other fields */
- (void)_beginCellEditing;
@end

@interface NSTextField (CRLayout)
/* The intrinsic width of a field used as static text (not editable, no bezel or border), or -1 for any other
   field. Such a field is a GtkEntry, which would otherwise ask for its default width of about 20 characters. */
- (int)_staticTextWidth;
@end

@interface NSTextField (CRTextNotifications)
/* Posts the notification (object: the control, no field editor here) and calls the delegate's method of the same
   name, like AppKit's text controls do */
- (void)_postTextNotification:(NSString *)name delegateSelector:(SEL)selector;
- (void)_textChangedByUser;
- (void)_textEndedEditing;
@end

/* Helpers for container subclasses (NSStackView, NSGridView) emitting Cassowary constraints */
typedef struct _CRLayoutSolveCtx _CRLayoutSolveCtx;
extern void _cr_layout_ctx_get_vars(_CRLayoutSolveCtx *ctx, NSView *view,
                                    uint32_t *outL, uint32_t *outT, uint32_t *outW, uint32_t *outH);
extern uint32_t _cr_layout_ctx_new_var(_CRLayoutSolveCtx *ctx);
extern uint32_t _cr_layout_ctx_baseline_var(_CRLayoutSolveCtx *ctx, NSView *view);
extern int _cr_layout_ctx_add_eq(_CRLayoutSolveCtx *ctx,
                                 const uint32_t *vars, const double *coeffs, int n,
                                 double constant, int rel, double priority);

@interface NSSplitViewItem (CRInternal)
- (void)_attachToController:(NSSplitViewController *)controller;
@end

/* Used by NSSplitViewController to configure the panes of its split view */
@interface NSSplitView (CRInternal)
- (void)_configureSubview:(NSView *)view
          holdingPriority:(float)holding
             minThickness:(CGFloat)minThickness
             maxThickness:(CGFloat)maxThickness
                collapsed:(BOOL)collapsed;
- (void)_setSubview:(NSView *)view collapsed:(BOOL)collapsed;
- (void)_setSubview:(NSView *)view collapseHandler:(void (^)(void))handler;
- (void)_setSubview:(NSView *)view expandHandler:(void (^)(void))handler;
@end

#endif /* APEKITTEN_APPKIT_INTERNAL_H */
