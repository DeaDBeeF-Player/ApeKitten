#ifndef CRIOLLO_APPKIT_INTERNAL_H
#define CRIOLLO_APPKIT_INTERNAL_H

#import <AppKit/AppKit.h>
#import <gtk/gtk.h>

extern void _CRGraphicsContextPushCairo(void *cairoCtx, CGFloat height, BOOL flipped);
extern void _CRGraphicsContextPop(void);
extern NSString *_CRSystemFontFamily(void);
extern void _CRAppWindowOpened(void);
extern BOOL _CRAppWindowClosed(void);
extern GtkWidget *_CRMenuCreateMenuBarWidget(NSMenu *menu, GtkWidget *actionTargetWidget);
/* A GtkImage showing an NSImage, or NULL (pixelSize 0: the size of the picture) */
extern GtkWidget *_cr_image_widget_for_nsimage(NSImage *image, int pixelSize);
extern GtkWidget *_cr_trimmed_image_widget_for_nsimage(NSImage *image, int size, NSColor *tint);
extern GtkWidget *_CRToolbarCreateWidget(NSToolbar *toolbar, NSMutableArray *retainedItems);
extern void _CRDisconnectWidgetSignals(GtkWidget *widget, gpointer data);
extern void _CRDisconnectWidgetTreeSignals(GtkWidget *widget, gpointer data);

/* Debugging aids, see docs/debugging.md */
extern void CRDebugDumpWidgetTrees(void);
extern void _CRDebugInstall(void);

@interface NSView () {
@protected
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
    GtkDropTarget *_dropTarget;
    double _dragStartX;
    double _dragStartY;
    double _lastDragOffsetX;
    double _lastDragOffsetY;
    /* Active Auto Layout constraints whose views are this view's subviews */
    NSMutableArray<NSLayoutConstraint *> *_layoutConstraints;
    /* The frame the app asked for; the basis for autoresizing masks. _frame is the allocated one. */
    NSRect _designFrame;
    /* The view controller whose view this is, for the responder chain of actions */
    __weak NSViewController *_owningController;
    NSMutableArray<NSTrackingArea *> *_trackingAreas;
}
- (GtkWidget *)_gtkWidget;
- (GtkWidget *)_createGtkWidget;
- (void)_applyRequestedSizeWidth:(int)w height:(int)h;
- (void)_requestedSizeWidth:(int *)outW height:(int *)outH;
- (void)_setSuperview:(NSView *)sv;
- (void)_setWindow:(NSWindow *)win;
- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH;
@end

/* The view's controller, which takes part in the chain of actions with a nil target */
@interface NSView (CRController)
- (NSViewController *)_owningController;
- (void)_setOwningController:(NSViewController *)controller;
@end

/* A toolbar was shown or hidden: the windows that have it update */
extern void _CRWindowToolbarsChanged(void);

/* The window actions go to: the key one, or else the last one shown, or else the main window */
extern NSWindow *_CRActiveWindow(void);

/* Last pointer position in window coordinates (updated by NSView input callbacks; offscreen when left) */
extern NSPoint _CRMouseLocation;

/* Layout container behaviour, implemented in NSView.m */
@interface NSView (CRLayout)
- (void)_addConstraint:(NSLayoutConstraint *)constraint;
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

/* A view whose controls do not fit asks its window for more room */
@interface NSWindow (CRInternal)
- (void)_requestContentGrowBy:(int)extra;
- (GtkWidget *)_gtkWindowWidget;
@end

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

#endif /* CRIOLLO_APPKIT_INTERNAL_H */
