/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRViewLayout.h: the shared layout code (NSLayoutConstraint.m, NSViewLayout.m, NSStackView.m). No toolkit header and
 * no toolkit type here: what the code needs from the widgets is in backend/_crb_layout.h.
 */
#ifndef APEKITTEN_CRVIEWLAYOUT_H
#define APEKITTEN_CRVIEWLAYOUT_H

#import <AppKit/AppKit.h>
#import "backend/_crb_layout.h"

/* --- Constraints and anchors --- */

typedef enum {
    _CRAnchorLeading = 0,
    _CRAnchorTrailing,
    _CRAnchorTop,
    _CRAnchorBottom,
    _CRAnchorCenterX,
    _CRAnchorCenterY,
    _CRAnchorWidth,
    _CRAnchorHeight,
    _CRAnchorFirstBaseline
} _CRAnchorKind;

@interface NSLayoutConstraint () {
@public
    __weak NSView *_firstView;
    _CRAnchorKind _firstKind;
    __weak NSView *_secondView;
    _CRAnchorKind _secondKind;
    __weak NSView *_ownerView;
    CGFloat _constant;
    CGFloat _multiplier;  /* applied to the second anchor's value; 1.0 unless given */
    int _relation;        /* -1: <=, 0: ==, +1: >= */
    BOOL _hasSecond;
    BOOL _active;
}
@end

@interface NSLayoutAnchor () {
@public
    __weak NSView *_view;
    _CRAnchorKind _kind;
}
@end

/* --- The part of a view the layout code works with; the rest of the instance variables is in
   _CRView.h --- */

@interface NSView () {
@public
    NSRect _frame;
    int _maxRequestedWidth; /* from "width <= constant"; 0 when there is none. Toolbars read it. */
    int _requestedWidth;
    int _requestedHeight;
    __weak NSView *_superview;
    NSMutableArray<NSView *> *_subviews;
    BOOL _hidden;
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
    /* The frame the app asked for; the basis for autoresizing masks, relative to the superview's design frame. _frame
       is the allocated one. */
    NSRect _designFrame;
    /* The program (or an autoresizing mask) set the size since the widget was last given one: until then the bounds
       are the frame's size, not the widget's */
    BOOL _sizeAheadOfPeer;
    /* The same for its origin, and for a view which has just been added: the widget was not placed there yet */
    BOOL _originAheadOfPeer;
    /* The layout is giving the view its frame with -setFrame:, as a subclass overrides that or one of the methods which it
       calls: NSView's own methods then only store it. It is not what the program asked for, and asks for no new layout. */
    BOOL _frameFromLayout;
    /* -setFrame: is calling -setFrameOrigin: and -setFrameSize:, both for every frame: the one whose part stays as it is
       changes nothing and asks for no layout */
    BOOL _inSetFrame;
    /* setFrame: posts the frame's notification once, not the -setFrameOrigin: and -setFrameSize: it calls */
    int _framePostsHeld;
    /* What the widget of a hidden view asks for: a widget which does not show is measured as nothing, so this is noted
       when the view is hidden, and when something changes the size after that. The heights are those at _hiddenWidth
       (0: at the natural width) if they depend on the width; the baseline is that of the natural height, -1 for none. */
    int _hiddenMinW, _hiddenNatW, _hiddenMinH, _hiddenNatH;
    int _hiddenWidth, _hiddenBaseline;
}
/* Something changed the size which the view's widget asks for: a hidden view has it noted again (NSView.m) */
- (void)_widgetSizeChanged;
/* Posts NSViewFrameDidChangeNotification when the frame is no longer the old one (NSView.m) */
- (void)_postFrameChangeFrom:(NSRect)old;
/* The design frame of a frame which the program gives the view in its superview as it is now (NSView.m) */
- (NSRect)_designFrameForFrame:(NSRect)frame;
/* The view was added to its superview with the frame it has: makes the design frame which gives that (NSView.m) */
- (void)_takeFrameIntoSuperview;
/* The view's widget, NULL if it has none (NSView.m) */
- (CRViewPeer)_peer;
@end

/* Layout container behaviour, implemented in NSViewLayout.m */
@interface NSView (CRLayout)
- (void)_applyRequestedSizeWidth:(int)w height:(int)h;
- (void)_requestedSizeWidth:(int *)outW height:(int *)outH;
- (void)_syncSizeConstraints;
/* The intrinsic size which -_syncSizeConstraints turns into the size request of the widget: -intrinsicContentSize, or
   no size for a view whose widget must be free to be narrower */
- (NSSize)_sizeRequestIntrinsicContentSize;
/* The intrinsic size which layout works with: -intrinsicContentSize, except for the built-in controls, whose size layout
   asks of their widgets (they report AppKit's natural size from -intrinsicContentSize); a subclass of one which gives
   its own -intrinsicContentSize is placed at that */
- (NSSize)_layoutIntrinsicContentSize;
- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH;
- (void)_addConstraint:(NSLayoutConstraint *)constraint;
- (void)_removeConstraint:(NSLayoutConstraint *)constraint;
- (void)_invalidateAutoLayout;
- (void)_emitContainerConstraintsIntoSolver:(void *)ctx;
- (void)_layoutSubviewsWidth:(int)W height:(int)H;
- (void)_noteAllocatedWidth:(int)W height:(int)H;
- (NSRect)_autoresizedFrameForParentWidth:(int)W height:(int)H;
- (NSRect)_designFrameAutoresizedFrom:(NSSize)from to:(NSSize)to;
/* The design size changed from oldSize: the design frames of the subviews follow their autoresizing masks, so that
   they stay the right basis for the layout (NSView.autoresizesSubviews) */
- (void)_autoresizeSubviewsFromSize:(NSSize)oldSize;
- (void)_setMaxRequestedWidth:(int)width;
- (int)_maxRequestedWidth;
/* Places this view in its parent (top left origin, in pixels) and allocates its widget */
- (void)_allocateInParentX:(int)x y:(int)y width:(int)w height:(int)h;
/* The same for a view whose frame has another origin than its place in the parent */
- (void)_allocateInParentX:(int)x y:(int)y width:(int)w height:(int)h frameOrigin:(NSPoint)origin;
/* The first one without the notification and without a call of -setFrame: for a subclass which would hear of it, for a
   caller which still adjusts the frame */
- (void)_placeInParentX:(int)x y:(int)y width:(int)w height:(int)h;
/* Allocates the subviews now, from the size the view has: for a view which adds subviews between two layout passes of
   the toolkit (the rows of a table), so that they do not wait for a pass which the toolkit may not make */
- (void)_layoutNow;
/* Gives the views below this one their frames now, for -layoutSubtreeIfNeeded; their widgets follow with the next
   layout of the toolkit */
- (void)_layoutFramesBelow;
/* For a view which places its subviews itself: the size it asks for (the default: none) */
- (void)_measureOwnLayoutVertical:(BOOL)vertical minimum:(int *)minimum natural:(int *)natural;
/* If the view is the document of a scroll view: what says its size changed, constraints or the mask */
- (void)_documentChanged;
@end

/* Whether the container leaves a hidden view in it out of the layout: it takes no room, and nor does what is in it */
@interface NSStackView (CRLeftOut)
- (BOOL)_leavesOutHiddenView:(NSView *)view;
@end
@interface NSGridView (CRLeftOut)
- (BOOL)_leavesOutHiddenView:(NSView *)view;
@end

/* The size of the document view (NSScrollView.m) */
@interface NSScrollView (CRDocumentSize)
/* What says the size of the document changed: finds out whether it fills what shows, and tells the peer */
- (void)_syncDocument;
/* The same after the program gave the document a frame */
- (void)_documentGotFrame;
/* The document has a size of its own on this axis; else it fills what shows, if that is more than it needs */
- (BOOL)_documentFitsVertical:(BOOL)vertical;
/* The size which the frame of the document says, 0 where it fills what shows; NO if constraints say the size */
- (BOOL)_documentSize:(CGFloat *)size vertical:(BOOL)vertical;
/* The document can be wider than what shows */
- (BOOL)_documentScrollsSideways;
@end

@interface NSTextField (CRLayout)
/* The intrinsic width of a field used as static text (not editable, no bezel or border), or -1 for any other
   field. Such a field is a text entry, which would otherwise ask for its default width of about 20 characters. */
- (int)_staticTextWidth;

/* A label whose text has several runs is drawn by the shared code (NSTextField.m), and the layout asks it, not the
   toolkit's widget, for its sizes. Widths and heights are those of the frame (with the padding of a label). */
- (BOOL)_isDrawnLabel;
- (BOOL)_drawnLabelWraps;
/* The least and the natural width: a wrapping label can be as narrow as its widest word */
- (void)_drawnMinWidth:(int *)minimum naturalWidth:(int *)natural;
- (int)_drawnHeightForWidth:(int)frameWidth;
/* The baseline of the first line from the top of the frame, -1 if there is no text */
- (int)_drawnBaselineForWidth:(int)frameWidth height:(int)frameHeight;
@end

/* The frame of a view with this autoresizing mask when its superview's size changes (NSViewLayout.m) */
extern NSRect _CRFrameAutoresized(NSRect frame, NSUInteger mask, NSSize from, NSSize to);

/* A layout was asked for: noted in case this happens inside of one, in an override of -setFrame: (NSViewLayout.m) */
extern void _CRViewLayoutAsked(void);

/* Takes the constraints which refer to a view out of `container` and its ancestors (the view is leaving them) */
extern void _CRViewRemoveConstraintsToView(NSView *container, NSView *view);

/* --- For the backend's measure and allocate callbacks. `peer` is the view's widget, one which hosts subviews. --- */

/* Whether the height the view asks for depends on the width it gets */
extern BOOL _CRViewLayoutDependsOnWidth(NSView *view, CRViewPeer peer);
/* The minimum and natural size along one axis; forSize is the size along the other one, or -1 */
extern void _CRViewLayoutMeasure(NSView *view, CRViewPeer peer, BOOL vertical, int forSize, int *minimum, int *natural);
/* The widget got its size: lays out the subviews */
extern void _CRViewLayoutAllocate(NSView *view, CRViewPeer peer, int width, int height);

/* How often the constraints of a tree of views were solved since the start, to measure or to place it (for the tests: it
   is what a layout costs) */
extern unsigned long _CRViewLayoutSolveCount(void);

/* The natural size of the view's widget, NSViewNoIntrinsicMetric along the axes named: what a built-in control reports
   from -intrinsicContentSize (NSViewLayout.m) */
extern NSSize _CRWidgetIntrinsicSize(NSView *view, BOOL noWidth, BOOL noHeight);
/* What layout uses for a built-in control of the class `builtin` (-_layoutIntrinsicContentSize): no size, unless the
   view's class gives an -intrinsicContentSize of its own */
extern NSSize _CRBuiltinLayoutIntrinsicSize(NSView *view, Class builtin);

/* The sizes of a box (NSBox.m), NSViewNoIntrinsicMetric both ways when it shows no title */
@interface NSBox (CRTitle)
- (NSSize)_titleIntrinsicSize; /* what it tells of itself: the title alone */
- (NSSize)_emptySize;          /* the title with the margins around an empty content view */
@end

/* --- Helpers for container subclasses (NSStackView, NSGridView) emitting Cassowary constraints --- */

typedef struct _CRLayoutSolveCtx _CRLayoutSolveCtx;
extern void _cr_layout_ctx_get_vars(_CRLayoutSolveCtx *ctx, NSView *view,
                                    uint32_t *outL, uint32_t *outT, uint32_t *outW, uint32_t *outH);
/* Whether the view has a size of its own along the axis; `size` gets it (0 for a stack or grid) */
extern BOOL _cr_layout_ctx_intrinsic(_CRLayoutSolveCtx *ctx, NSView *view, BOOL vertical, int *size);
extern uint32_t _cr_layout_ctx_new_var(_CRLayoutSolveCtx *ctx);
extern uint32_t _cr_layout_ctx_baseline_var(_CRLayoutSolveCtx *ctx, NSView *view);
/* What a row which aligns the first or the last baselines of its views puts on one line, as the sum of the terms and the
   constant (how many terms; 0: the view is not in the layout). A view without a text has a place too, as in AppKit
   (macOS 27): a picture or a progress indicator its bottom, other views their top, or for the last baseline their
   bottom. */
extern int _cr_layout_ctx_row_baseline(_CRLayoutSolveCtx *ctx, NSView *view, BOOL last, uint32_t vars[2],
                                       double coeffs[2], double *constant);
extern int _cr_layout_ctx_add_eq(_CRLayoutSolveCtx *ctx,
                                 const uint32_t *vars, const double *coeffs, int n,
                                 double constant, int rel, double priority);

#endif /* APEKITTEN_CRVIEWLAYOUT_H */
