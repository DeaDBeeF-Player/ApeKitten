/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The view tree: superviews and subviews, frames, bounds and coordinates, hit testing, hidden and needs-display, layers
 * and the order of drawing, cursor rects and tracking areas, the view's place in the responder chain. The peer of a view
 * is reached through the _crb_ functions of backend/_crb_view.h and backend/_crb_layout.h; no toolkit header or type.
 */

#import "_CRView.h"
#import "_CRControls.h"
#import "_CRMenus.h"
#import "_CRToolbar.h"
#import "_CRWindow.h"
#import "_CRAnimation.h"
#import "backend/_crb_drawing.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <float.h>
#import <math.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* A cursor rect of a view */
@interface _CRCursorRect : NSObject {
@public
    NSRect rect;
    NSCursor *cursor;
}
@end
@implementation _CRCursorRect
@end

/* The views which the pointer has to be followed for: those with tracking areas, and those which make them in
   -updateTrackingAreas */
@interface _CRTrackingView : NSObject {
@public
    __weak NSView *view;
}
@end
@implementation _CRTrackingView
@end

static NSMutableArray<_CRTrackingView *> *g_trackingViews;

static void _cr_tracking_view_add(NSView *view) {
    if (view->_tracksPointer) return;
    view->_tracksPointer = YES;
    if (!g_trackingViews) g_trackingViews = [NSMutableArray array];
    _CRTrackingView *entry = [[_CRTrackingView alloc] init];
    entry->view = view;
    [g_trackingViews addObject:entry];
}

static BOOL _cr_overrides_update_tracking_areas(NSView *view) {
    return class_getMethodImplementation(object_getClass(view), @selector(updateTrackingAreas)) !=
           class_getMethodImplementation([NSView class], @selector(updateTrackingAreas));
}

/* As in AppKit, when the first responder is in the view (or is it) the window becomes the first responder. The focus of
   the toolkit must not stay on a peer which is no longer in the window either: GTK 4 then delivers no key to the window
   at all (for example Escape, after the pane with the focused list was replaced by another one). */
void _CRViewDropFocus(NSWindow *window, NSView *view) {
    if (!window || !view) return;
    NSResponder *fr = window.firstResponder;
    for (NSResponder *r = fr; [r isKindOfClass:[NSView class]]; r = [(NSView *)r superview]) {
        if (r != view) continue;
        if (![window makeFirstResponder:nil] && [fr isKindOfClass:[NSTextField class]] && ![(NSTextField *)fr _cellTable]) {
            /* the delegate of a field keeps the edit going: the field goes anyway, without the end of its edit (measured
               on macOS) */
            [(NSTextField *)fr _forgetEditing];
            [window makeFirstResponder:nil];
        }
        break;
    }
    CRViewPeer peer = [view _peer];
    if (peer) _crb_view_drop_focus(peer);
}

@implementation NSView

@synthesize animations = _animations;

- (instancetype)init {
    return [self initWithFrame:NSZeroRect];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    (void)coder;
    return [self initWithFrame:NSZeroRect];
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super init];
    if (self) {
        [NSApplication sharedApplication];
        _frame = frameRect;
        _designFrame = frameRect;
        _requestedWidth = -1;
        _requestedHeight = -1;
        _huggingH = NSLayoutPriorityDefaultLow;
        _huggingV = NSLayoutPriorityDefaultLow;
        _compressionResistanceH = NSLayoutPriorityDefaultHigh;
        _compressionResistanceV = NSLayoutPriorityDefaultHigh;
        _translatesAutoresizingMaskIntoConstraints = YES;
        _autoresizesSubviews = YES;
        _needsLayout = YES;
        _postsFrameChangedNotifications = YES;
        _postsBoundsChangedNotifications = YES;
        if (_cr_overrides_update_tracking_areas(self)) _cr_tracking_view_add(self);
        _subviews = [NSMutableArray array];

        _peer = [self _createPeer];
        if (_peer) {
            _crb_view_adopt(_peer, (__bridge void *)self);
            NSSize intrinsic = [self _layoutIntrinsicContentSize];
            if (intrinsic.width > 0.0) {
                _requestedWidth = (int)intrinsic.width;
            }
            if (intrinsic.height > 0.0) {
                _requestedHeight = (int)intrinsic.height;
            }
            if (_requestedWidth > 0 || _requestedHeight > 0) {
                _crb_view_set_size_request(_peer, _requestedWidth, _requestedHeight);
            }
        }
    }
    return self;
}

- (void)dealloc {
    if (_peer) {
        /* The subviews which live on leave with their peers: else a peer keeps its dead parent, and the view cannot be
           added anywhere else (their weak superview is nil already) */
        for (NSView *sub in _subviews) {
            if (sub->_peer && _crb_view_parent(sub->_peer) == _peer) _crb_view_remove_from_parent(sub->_peer);
        }
        _crb_view_release(_peer, (__bridge void *)self);
        _peer = NULL;
    }
}

- (CRViewPeer)_createPeer {
    /* A plain peer: it hosts subviews, runs the constraint solver, and draws drawRect: */
    BOOL hasDraw = (class_getMethodImplementation(object_getClass(self), @selector(drawRect:)) !=
                    class_getMethodImplementation([NSView class], @selector(drawRect:)));
    BOOL hasCustomLayout = (class_getMethodImplementation(object_getClass(self), @selector(_layoutSubviewsWidth:height:)) !=
                            class_getMethodImplementation([NSView class], @selector(_layoutSubviewsWidth:height:)));
    return _crb_view_create((__bridge void *)self, hasDraw, hasCustomLayout);
}

- (CRViewPeer)_peer { return _peer; }

/* --- The tree --- */

/* As in AppKit, the superview of a scroll view's document view is the clip view, and programs rely on it. The scroll
   view scrolls the peer itself, so internally the document view hangs directly under the scroll view. */
static NSView *_cr_outward_superview(NSView *view, NSView *sv) {
    if ([sv isKindOfClass:[NSScrollView class]] && [(NSScrollView *)sv documentView] == view) {
        return [(NSScrollView *)sv contentView];
    }
    return sv;
}

- (NSView *)superview { return _cr_outward_superview(self, _superview); }

- (BOOL)isDescendantOf:(NSView *)view {
    for (NSView *cur = self; cur; cur = cur.superview) {
        if (cur == view) return YES;
    }
    return NO;
}

- (NSArray<NSView *> *)_viewsBelow { return _subviews ? [_subviews copy] : @[]; }

/* The window of a view by the windows which the views above it were given (a view is in a window when the window's
   content view, its toolbar or the content of its popover is that view or above it) */
static NSWindow *_cr_window_by_superviews(NSView *view) {
    for (NSView *cur = view; cur; cur = cur->_superview) {
        if (cur->_windowIsBefore) return cur->_windowBefore;
        if (cur->_window) return cur->_window;
        if (cur->_hostWindow) return cur->_hostWindow;
    }
    return nil;
}

- (void)viewWillMoveToWindow:(NSWindow *)newWindow { (void)newWindow; }
- (void)viewDidMoveToWindow {}
- (void)viewWillMoveToSuperview:(NSView *)newSuperview { (void)newSuperview; }
- (void)viewDidMoveToSuperview {}

/* The view stays in its window, for all who ask, until it is told of the new one */
static void _cr_hold_window(NSView *view, NSWindow *window) {
    view->_windowBefore = window;
    view->_windowIsBefore = YES;
}

static void _cr_release_window(NSView *view) {
    view->_windowIsBefore = NO;
    view->_windowBefore = nil;
}

/* What the view controllers in a view which changes its window are told: their views could be seen before (leaves) and can
   be seen afterwards (then they get to `appearing`) */
typedef struct {
    BOOL leaves;
    __unsafe_unretained NSMutableArray<NSViewController *> *appearing;
} _CRSightChange;

/* The superview or the window of the view, which is held in oldWindow, was set: tells the view and every view below it.
   In AppKit's order (measured): viewWillMoveToWindow: goes to the outer view first, viewDidMoveToWindow to the inner one,
   and each view is in its old window until it was told that it will move. The controller of a view hears that the view
   will disappear or appear just before, and that it did disappear just after the view hears of its window. */
static void _cr_tell_window_change(NSView *view, NSWindow *oldWindow, NSWindow *newWindow, _CRSightChange sight) {
    NSViewController *controller = sight.leaves || sight.appearing ? [view _owningController] : nil;
    if (controller && sight.leaves) {
        [controller _crWillDisappear];
        if (sight.appearing) [controller _crDidDisappear];
    }
    if (controller && sight.appearing) {
        [controller _crWillAppear];
        [sight.appearing addObject:controller];
    }
    [view viewWillMoveToWindow:newWindow];
    if (view->_windowIsBefore) { /* (else it was moved again meanwhile, and told of that) */
        NSArray<NSView *> *below = [view _viewsBelow];
        for (NSView *sub in below) {
            if (!sub->_keptInToolbar) _cr_hold_window(sub, oldWindow);
        }
        _cr_release_window(view);
        for (NSView *sub in below) {
            if (!sub->_windowIsBefore) continue;
            _cr_tell_window_change(sub, oldWindow, newWindow, _CRViewHidesInSuperview(sub) ? (_CRSightChange){0} : sight);
        }
        [view viewDidMoveToWindow];
    }
    if (controller && sight.leaves && !sight.appearing) [controller _crDidDisappear];
}

/* Everything in a view which came into a window hears of the scale factor there, whatever it was before, as in AppKit: the
   outer views first, when all have heard of the window */
static void _cr_tell_backing(NSView *view) {
    if (view->_keptInToolbar) return;
    [view viewDidChangeBackingProperties];
    for (NSView *sub in [view _viewsBelow]) _cr_tell_backing(sub);
}

/* The view, which is held in oldWindow, and those in it are in newWindow now */
- (void)_tellMovedFrom:(NSWindow *)oldWindow to:(NSWindow *)newWindow sight:(_CRSightChange)sight {
    _cr_tell_window_change(self, oldWindow, newWindow, sight);
    if (newWindow && newWindow != oldWindow && _cr_window_by_superviews(self) == newWindow) _cr_tell_backing(self);
}

/* After what decides the window (but the superview) was set */
- (void)_tellIfWindowIsNot:(NSWindow *)oldWindow {
    NSWindow *newWindow = _cr_window_by_superviews(self);
    if (oldWindow == newWindow) return;
    _cr_hold_window(self, oldWindow);
    [self _tellMovedFrom:oldWindow to:newWindow sight:(_CRSightChange){0}];
}

/* A subview which comes or goes changes the size of nothing around sv: it is a row of a table, or in one. The backend, which
   is told of it, lays out what has to be then; else a layout is asked for, up to the root of it. */
static BOOL _cr_changes_layout_inside(NSView *sv, NSView *subview) {
    if (!_crb_view_has_layout_inside(sv->_peer) && !_crb_view_has_layout_inside(subview->_peer)) return NO;
    _CRViewLayoutAsked();
    return YES;
}

/* Takes the view, which goes to `to`, out of the subviews of its superview. Nothing is told but -willRemoveSubview:. */
- (void)_leaveSuperviewFor:(NSView *)to {
    NSView *sv = _superview;
    [sv willRemoveSubview:self];
    [sv->_subviews removeObject:self];
    if (to == sv) return; /* it only goes to the top: its constraints, the focus and its place among the peers stay */
    /* Remove any constraints referencing this view from ancestors */
    _CRViewRemoveConstraintsToView(sv, self);
    /* As in AppKit, taking the first responder (or the view around it) out of the window makes the window the first
       responder */
    _CRViewDropFocus(self.window, self);
    BOOL inside = _cr_changes_layout_inside(sv, self);
    if (_peer) {
        _crb_view_remove_from_parent(_peer);
        _crb_view_set_layout_inside(_peer, NO); /* (its next superview may go by its size) */
    }
    _hasSolvedLayout = NO;
    if (!inside) [sv _invalidateAutoLayout];
}

/* The one way to another superview (nil: none), which tells the view and the views in it once, as AppKit does
   (measured): it will move to the superview, it did; then of the window, also when it stays the same one.
   leaves: it is among the subviews of the superview which it has, and is taken out; else the container which has it does
   that. arrives: it becomes the last of the subviews of the new one; else the container keeps it. */
- (void)_moveToSuperview:(NSView *)sv leaves:(BOOL)leaves arrives:(BOOL)arrives {
    NSView *from = _superview;
    if (!_keptInToolbar) {
        [self viewWillMoveToSuperview:_cr_outward_superview(self, sv)];
        if (_superview != from) return; /* it was moved meanwhile, and told of that */
    }
    NSWindow *oldWindow = _cr_window_by_superviews(self);
    /* (of the content of a popover only the popover knows when it comes and goes) */
    BOOL inPopover = [_owningController _crIsPresentInPopover];
    BOOL wasShown = !inPopover && _CRViewIsShown(self);
    _cr_hold_window(self, oldWindow);
    if (leaves && from) [self _leaveSuperviewFor:sv];
    NSWindow *newWindow = _window ?: (sv ? _cr_window_by_superviews(sv) : nil);
    BOOL shown = !inPopover && !_hidden && sv && _CRViewIsShown(sv);
    _hostWindow = nil;
    _superview = sv;
    _cursorRectsValid = NO;
    if (arrives) {
        if (!sv->_subviews) sv->_subviews = [NSMutableArray array];
        [sv->_subviews addObject:self];
    }
    if (_keptInToolbar) {
        _cr_release_window(self);
        return;
    }
    if (oldWindow == newWindow && wasShown != shown) {
        /* out of a hidden view, or into one */
        _CRViewShownDidChange(_CRViewSubtreeChange(self, shown), NO);
    }
    [self viewDidMoveToSuperview];
    if (!_windowIsBefore) return;
    if ((!oldWindow && !newWindow) || (from == sv && !leaves)) {
        _cr_release_window(self);
        return;
    }
    BOOL otherWindow = oldWindow != newWindow;
    NSMutableArray<NSViewController *> *appearing = otherWindow && shown ? [NSMutableArray array] : nil;
    [self _tellMovedFrom:oldWindow to:newWindow sight:(_CRSightChange){ otherWindow && wasShown, appearing }];
    if (appearing.count) {
        _CRAppearanceChange *change = [[_CRAppearanceChange alloc] init];
        change->controllers = appearing;
        change->appearing = YES;
        _CRViewShownDidChangeLater(change);
    }
}

- (void)_setSuperview:(NSView *)sv {
    [self _moveToSuperview:sv leaves:NO arrives:NO];
}
- (void)_setWindow:(NSWindow *)win {
    NSWindow *oldWindow = _cr_window_by_superviews(self);
    _cr_release_window(self);
    _window = win;
    _cursorRectsValid = NO;
    [self _tellIfWindowIsNot:oldWindow];
}
- (void)_setHostWindow:(NSWindow *)win {
    NSWindow *oldWindow = _cr_window_by_superviews(self);
    _cr_release_window(self);
    _hostWindow = win;
    [win _crHostsView:self];
    [self _tellIfWindowIsNot:oldWindow];
}
- (void)_toolbar:(NSView *)oldBar wasBuiltInWindow:(NSWindow *)win {
    if (_superview && _superview == oldBar) [self removeFromSuperview]; /* the old toolbar's view may live on */
    _keptInToolbar = NO;
    [self _tellIfWindowIsNot:win];
}
- (NSArray<NSView *> *)subviews { return _subviews ? [_subviews copy] : @[]; }

- (NSViewController *)_owningController { return _owningController; }
- (void)_setOwningController:(NSViewController *)controller { _owningController = controller; }

- (NSResponder *)nextResponder {
    NSResponder *explicit = [super nextResponder];
    if (explicit) return explicit;
    if (_owningController) return _owningController;
    if (_superview) return _superview;
    return _window;
}

/* The menu a secondary click shows: the view's own menu, unless a subclass has something to say */
- (NSMenu *)menuForEvent:(NSEvent *)event {
    (void)event;
    return self.menu;
}

- (void)rightMouseDown:(NSEvent *)event {
    NSMenu *menu = [self menuForEvent:event];
    if (menu) {
        [NSMenu popUpContextMenu:menu withEvent:event forView:self];
        return;
    }
    [super rightMouseDown:event];
}

static CGFloat _cr_clamp(CGFloat value, CGFloat low, CGFloat high) { return fmin(fmax(value, low), high); }

- (void)showContextMenuForSelection:(id)sender {
    NSRect anchor = self.bounds;
    if ([self respondsToSelector:@selector(selectionAnchorRect)]) {
        anchor = ((id<NSViewContentSelectionInfo>)self).selectionAnchorRect;
    }
    NSMenu *menu = nil;
    /* (the menu of a pop-up button is the list which it opens) */
    if (!CGRectIsNull(anchor) && ![self isKindOfClass:[NSPopUpButton class]]) {
        /* The event is where the selection is, also out of sight: a menuForEvent: looks there for what it is about. (Its
           button is the secondary one as after a click; AppKit leaves it at 0.) */
        NSEvent *event = [[NSEvent alloc] init];
        event.type = NSEventTypeRightMouseDown;
        event.window = self.window;
        event.buttonNumber = 1;
        event.clickCount = 1;
        event.locationInWindow = [self convertPoint:NSMakePoint(NSMidX(anchor), NSMidY(anchor)) toView:nil];
        menu = [self menuForEvent:event];
    }
    if (!menu) {
        [super showContextMenuForSelection:sender];
        return;
    }
    NSRect area = [self _crMenuArea];
    if (!NSIsEmptyRect(area)) {
        CGFloat left = _cr_clamp(NSMinX(anchor), NSMinX(area), NSMaxX(area)), top = _cr_clamp(NSMinY(anchor), NSMinY(area), NSMaxY(area));
        anchor = NSMakeRect(left, top, _cr_clamp(NSMaxX(anchor), NSMinX(area), NSMaxX(area)) - left,
                            _cr_clamp(NSMaxY(anchor), NSMinY(area), NSMaxY(area)) - top);
    }
    [self _crShowContextMenu:menu beside:anchor];
}

- (NSRect)_crMenuArea { return [self _crShownRect]; }

- (void)_crShowContextMenu:(NSMenu *)menu beside:(NSRect)rect { _CRContextMenuOpenBeside(menu, self, rect); }

- (NSWindow *)window {
    for (NSView *cur = self; cur; cur = cur->_superview) {
        if (cur->_windowIsBefore) return cur->_windowBefore;
        if (cur->_window) return cur->_window;
        if (cur->_hostWindow) return cur->_hostWindow;
        if (cur->_outOfWindow) return nil;
    }
    /* What a program puts into the window by its peer is not linked to it through superviews. The peer is in the window,
       though. */
    return _peer ? _crb_view_window(_peer) : nil;
}

- (NSScrollView *)enclosingScrollView {
    NSView *below = self, *cur = _superview;
    while (cur) {
        /* (as in AppKit the header of a table is not in the scroll view which shows it: it does not scroll) */
        if ([cur isKindOfClass:[NSScrollView class]] && ![below isKindOfClass:[_CRTableHeaderClipView class]]) {
            return (NSScrollView *)cur;
        }
        below = cur;
        cur = cur->_superview;
    }
    return nil;
}

- (BOOL)isHidden { return _hidden; }
- (BOOL)isHiddenOrHasHiddenAncestor {
    NSView *cur = self;
    while (cur) {
        if (cur->_hidden) return YES;
        cur = cur->_superview;
    }
    return NO;
}
- (NSEdgeInsets)safeAreaInsets { return NSEdgeInsetsMake(0, 0, 0, 0); }

/* As AppKit: any view can have a tool tip, which shows when the pointer rests over it (or over a view in it which has
   none of its own) */
- (void)setToolTip:(NSString *)toolTip {
    _toolTip = [toolTip copy];
    if (_peer) _crb_view_set_tooltip(_peer, _toolTip);
}

/* A new peer of the view (a control which changed its kind) shows the tool tip too */
- (void)_applyToolTipToPeer {
    if (_peer && _toolTip.length > 0) _crb_view_set_tooltip(_peer, _toolTip);
}

- (void)setRefusesFirstResponder:(BOOL)refuses {
    if (_refusesFirstResponder == refuses) return;
    _refusesFirstResponder = refuses;
    if (_peer) _crb_view_update_tab_stop(_peer, (__bridge void *)self);
}

/* The size which the widget asks for, for the time it does not show */
- (void)_noteWidgetSize {
    _crb_view_measure(_peer, NO, -1, &_hiddenMinW, &_hiddenNatW);
    BOOL wraps = _hiddenWidth > 0 && _crb_view_height_depends_on_width(_peer);
    _crb_view_measure(_peer, YES, wraps ? MAX(_hiddenWidth, _hiddenMinW) : -1, &_hiddenMinH, &_hiddenNatH);
    int height = 0;
    _hiddenBaseline = -1;
    _crb_view_measure_baseline(_peer, &height, &_hiddenBaseline);
}

- (void)_widgetSizeChanged {
    if (!_hidden || !_peer || _crb_view_hosts_subviews(_peer)) return;
    _crb_view_set_visible(_peer, YES);
    [self _noteWidgetSize];
    _crb_view_set_visible(_peer, NO);
    [self _invalidateAutoLayout];
}

- (void)setHidden:(BOOL)hidden {
    if (_hidden == hidden) return;
    /* (the content of a popover has no superview: hiding it is not told of) */
    BOOL shown = !hidden && (_superview ? _CRViewIsShown(_superview) : [_window _crViewsAreShown]);
    _CRAppearanceChange *change = _CRViewShownWillChange(self, shown);
    if (hidden && _peer && !_crb_view_hosts_subviews(_peer)) {
        /* (GTK 3 shows a new widget only once it is in another one) */
        if (!_crb_view_parent(_peer)) _crb_view_set_visible(_peer, YES);
        _hiddenWidth = _hasSolvedLayout ? _solvedW : 0;
        [self _noteWidgetSize];
    }
    _hidden = hidden;
    if (_peer) {
        _crb_view_set_visible(_peer, hidden ? NO : YES);
    }
    [self _invalidateAutoLayout];
    [_superview _subviewHiddenDidChange:self];
    _CRViewShownDidChange(change, NO);
}

- (void)_subviewHiddenDidChange:(NSView *)view { (void)view; }

/* As in AppKit the last of the subviews stays what it is, and hears nothing. Another subview goes to the top: it is told
   of a move, but keeps its constraints and the focus. */
- (void)addSubview:(NSView *)view {
    if (!view || view == self) return;
    BOOL raised = view->_superview == self && [_subviews containsObject:view];
    if (raised && _subviews.lastObject == view) return;
    [view _moveToSuperview:self leaves:YES arrives:YES];
    if (view->_superview != self) return; /* it left again when it was told */
    if (raised) {
        NSUInteger at = [_subviews indexOfObject:view];
        if (at != NSNotFound) [self _restackSubview:view atIndex:at];
        [self didAddSubview:view];
        return;
    }
    [view _takeFrameIntoSuperview];
    view->_originAheadOfPeer = YES;

    /* Only a plain peer hosts children; button, paned or box based views manage their own */
    CRViewPeer child = [view _peer];
    if (child && _peer) {
        _crb_view_add_child(_peer, child);
    }
    if (!_cr_changes_layout_inside(self, view)) [self _invalidateAutoLayout];
    _CRTableRowTellAddedView(self, view);
    [self didAddSubview:view];
}

/* As in AppKit: above or below otherView, or above or below all subviews when it is nil (or not a subview). A view which
   is a subview already moves, without leaving the view (it keeps the focus and its constraints). */
- (void)addSubview:(NSView *)view positioned:(NSInteger)place relativeTo:(NSView *)otherView {
    if (!view || view == self) return;
    if (view->_superview != self) [self addSubview:view];
    /* (a subclass may have put it into a view of its own, or keep it outside of the subviews) */
    NSView *parent = view->_superview;
    if (!parent || view == otherView) return;
    NSMutableArray<NSView *> *siblings = parent->_subviews;
    NSUInteger from = [siblings indexOfObject:view];
    if (from == NSNotFound) return;
    [siblings removeObjectAtIndex:from];
    NSUInteger other = otherView ? [siblings indexOfObject:otherView] : NSNotFound;
    NSUInteger to;
    if (place == NSWindowBelow) {
        to = other == NSNotFound ? 0 : other;
    } else {
        to = other == NSNotFound ? siblings.count : other + 1;
    }
    [siblings insertObject:view atIndex:to];
    [parent _restackSubview:view atIndex:to];
}

/* The peer of the subview at this index goes to the same place among the peers of its siblings */
- (void)_restackSubview:(NSView *)view atIndex:(NSUInteger)index {
    CRViewPeer peer = view->_peer;
    if (!peer || !_peer || _crb_view_parent(peer) != _peer) return;
    for (NSUInteger i = index + 1; i < _subviews.count; i++) {
        CRViewPeer above = _subviews[i]->_peer;
        if (above && _crb_view_parent(above) == _peer) {
            _crb_view_restack(peer, above, NO);
            [self _invalidateAutoLayout];
            return;
        }
    }
    for (NSUInteger i = index; i > 0; i--) {
        CRViewPeer below = _subviews[i - 1]->_peer;
        if (below && _crb_view_parent(below) == _peer) {
            _crb_view_restack(peer, below, YES);
            [self _invalidateAutoLayout];
            return;
        }
    }
}

- (void)removeFromSuperview {
    if (_superview) [self _moveToSuperview:nil leaves:YES arrives:NO];
}

- (void)didAddSubview:(NSView *)subview { (void)subview; }
- (void)willRemoveSubview:(NSView *)subview { (void)subview; }

- (NSView *)_deepestViewContainingPeer:(CRViewPeer)target {
    if (!target) return nil;
    for (NSView *sv in _subviews) {
        NSView *found = [sv _deepestViewContainingPeer:target];
        if (found) return found;
    }
    if (_peer && _crb_view_contains(_peer, target)) {
        return self;
    }
    return nil;
}

/* --- Places ---
   Where a view is, is what its widget says: the toolkit scrolls and places some widgets itself. A frame which the program
   has set counts at once, though, as in AppKit, where it is all there is; the widget follows with the next layout. So the
   way between two views goes over the widgets, except for the steps from a view to its superview at which the frame of
   one of them is ahead of its widget. */

/* The size which the bounds have, for a view with a widget */
static NSSize _cr_own_size(NSView *view) {
    if (view->_peer && !view->_sizeAheadOfPeer) {
        int w = 0, h = 0;
        _crb_view_size(view->_peer, &w, &h);
        if (w > 1 || h > 1) return NSMakeSize((CGFloat)w, (CGFloat)h);
    }
    return view->_frame.size;
}

/* The place of the view in its superview is that of its frame, not (yet) that of its widget */
static BOOL _cr_place_is_ahead(NSView *view) {
    NSView *sv = view->_superview;
    if (!sv || !view->_peer || !sv->_peer) return NO;
    if (!view->_originAheadOfPeer && !view->_sizeAheadOfPeer && !sv->_sizeAheadOfPeer) return NO;
    /* (only where the layout places the widget by the frame) */
    return _crb_view_hosts_subviews(sv->_peer) && !_crb_view_has_custom_layout(sv->_peer) &&
           _crb_view_parent(view->_peer) == sv->_peer;
}

/* Takes a point of the view, counted from its top left, up over the steps at which the frames are ahead. Afterwards
   `view` is the view the point is in, which is `top` or one below it whose place in `top` the widgets know. */
static BOOL _cr_lift_point(NSView *__strong *view, NSView *top, double *x, double *y) {
    for (NSView *v = *view; v && v != top; v = v->_superview) {
        if (!_cr_place_is_ahead(v)) continue;
        if (v != *view && !_crb_view_translate_point((*view)->_peer, v->_peer, *x, *y, x, y)) return NO;
        NSView *sv = v->_superview;
        NSRect f = v->_frame;
        *x += f.origin.x;
        *y += sv.isFlipped ? f.origin.y : _cr_own_size(sv).height - NSMaxY(f);
        *view = sv;
    }
    return YES;
}

static BOOL _cr_is_in(NSView *view, NSView *other) {
    while (view && view != other) view = view->_superview;
    return view != nil;
}

/* The point of one view with a widget in the coordinates of another one; NO if they are not in the same window */
static BOOL _cr_convert_between(NSView *from, BOOL fromFlipped, NSView *to, BOOL toFlipped, NSPoint *point) {
    /* (single precision, as GTK 4 takes points) */
    double y = fromFlipped ? (double)(float)point->y : (double)((float)_cr_own_size(from).height - (float)point->y);
    double x = point->x, toX = 0, toY = 0;
    NSView *common = from, *fromTop = from, *toTop = to;
    while (common && !_cr_is_in(to, common)) common = common->_superview;
    if (!_cr_lift_point(&fromTop, common, &x, &y) || !_cr_lift_point(&toTop, common, &toX, &toY)) return NO;
    if (fromTop != toTop && !_crb_view_translate_point(fromTop->_peer, toTop->_peer, x, y, &x, &y)) return NO;
    *point = NSMakePoint(x - toX, toFlipped ? y - toY : _cr_own_size(to).height - (y - toY));
    return YES;
}

/* --- Hit testing --- */

/* A point given in the coordinates of the superview (the window's, for the content view) in the coordinates of this
   view; NO if the view is hidden or the point is not inside it */
- (BOOL)_getLocalPoint:(NSPoint *)out fromSuperviewPoint:(NSPoint)point {
    if (_hidden) return NO;
    NSPoint local;
    NSView *above = self.superview;
    if (_peer && above != _superview) {
        /* the document of a scroll view: its superview is the clip view, not the scroll view whose peer holds it */
        if (!_crb_view_is_visible(_peer)) return NO;
        local = [self convertPoint:point fromView:above];
        if (!NSPointInRect(local, self.bounds)) return NO;
    } else if (_peer) {
        if (!_crb_view_is_visible(_peer)) return NO;
        local = point;
        if (_superview && [_superview _peer] &&
            !_cr_convert_between(_superview, [_superview isFlipped], self, [self isFlipped], &local)) return NO;
        if (!NSPointInRect(local, self.bounds)) return NO;
    } else {
        /* no widget: by the frame, whose y runs as that of the superview does */
        if (!NSPointInRect(point, _frame)) return NO;
        local = NSMakePoint(point.x - _frame.origin.x, point.y - _frame.origin.y);
        if (_superview && [_superview isFlipped] != [self isFlipped]) local.y = _frame.size.height - local.y;
    }
    *out = local;
    return YES;
}

- (NSView *)hitTest:(NSPoint)point {
    NSPoint local;
    if (![self _getLocalPoint:&local fromSuperviewPoint:point]) return nil;
    for (NSInteger i = (NSInteger)_subviews.count - 1; i >= 0; i--) {
        NSView *hit = [_subviews[(NSUInteger)i] hitTest:local];
        if (hit) return hit;
    }
    return self;
}

- (BOOL)autoscroll:(NSEvent *)event { (void)event; return NO; }

/* --- Tracking areas --- */

- (void)addTrackingArea:(id)trackingArea {
    if (!trackingArea) return;
    if (!_trackingAreas) _trackingAreas = [NSMutableArray array];
    if (![_trackingAreas containsObject:trackingArea]) {
        [_trackingAreas addObject:trackingArea];
        _cr_tracking_view_add(self);
        /* as in AppKit the first event of an area which is added under the pointer is that the pointer leaves it: a view
           which replaces its area while the pointer is there is told of the end */
        NSTrackingArea *area = trackingArea;
        area->_pointerInside = _CRTrackingAreaHasPointer(self, area);
        area->_assumedInside = !area->_pointerInside && (area.options & NSTrackingAssumeInside);
    }
}
- (void)removeTrackingArea:(id)trackingArea {
    if ([_trackingAreas containsObject:trackingArea]) {
        NSTrackingArea *area = trackingArea;
        area->_pointerInside = area->_assumedInside = area->_cursorAsked = NO;
        area->_cursor = nil;
        [_trackingAreas removeObject:area];
    }
}
- (void)updateTrackingAreas {}

/* -updateTrackingAreas is called as the cursor rects are made again: when the pointer moves, if the place, the size or
   what shows of the view is not what it was the last time */
- (void)_crUpdateTrackingAreas {
    if (!_cr_overrides_update_tracking_areas(self)) return;
    NSRect visible = [self _crShownRect];
    NSWindow *window = self.window;
    if (_trackingUpdated && NSEqualRects(_frame, _trackingStampFrame) && NSEqualRects(visible, _trackingStampVisible) &&
        window == _trackingStampWindow) return;
    _trackingUpdated = YES;
    _trackingStampFrame = _frame;
    _trackingStampVisible = visible;
    _trackingStampWindow = window;
    [self updateTrackingAreas];
}

/* In the rect or on its edges, except for the right and the lower one (as NSMouseInRect) */
static BOOL _cr_mouse_in_rect(NSPoint p, NSRect r, BOOL flipped) {
    if (p.x < NSMinX(r) || p.x >= NSMaxX(r)) return NO;
    return flipped ? p.y >= NSMinY(r) && p.y < NSMaxY(r) : p.y > NSMinY(r) && p.y <= NSMaxY(r);
}

- (NSArray<NSTrackingArea *> *)_crTrackingAreasAtWindowPoint:(NSPoint)point {
    if (_trackingAreas.count == 0 || self.isHiddenOrHasHiddenAncestor) return @[];
    if (_peer && !_crb_view_is_visible(_peer)) return @[];
    /* only what shows of the view: what the views around it cut off does not count */
    for (NSView *v = self; v; v = v.superview) {
        if ([v isKindOfClass:[_CRTableHeaderClipView class]]) continue; /* (as wide as the table) */
        if (!_cr_mouse_in_rect([v convertPoint:point fromView:nil], v.bounds, v.isFlipped)) return @[];
        if (v->_window) break; /* the content view */
    }
    NSPoint local = [self convertPoint:point fromView:nil];
    NSMutableArray *areas = [NSMutableArray array];
    for (NSTrackingArea *area in _trackingAreas) {
        if (!_CRTrackingAreaIsActive(self, area)) continue;
        if ((area.options & NSTrackingInVisibleRect) || _cr_mouse_in_rect(local, area.rect, self.isFlipped)) {
            [areas addObject:area];
        }
    }
    return areas;
}
- (NSArray<NSTrackingArea *> *)_crTrackingAreas { return [_trackingAreas copy]; }

- (NSArray<NSTrackingArea *> *)trackingAreas {
    return _trackingAreas ? [_trackingAreas copy] : @[];
}

/* The outermost view: the content view of the window, or a view which is shown outside of it (a toolbar, a popover) */
NSView *_CRTrackingRoot(NSView *view) {
    while (view && !view->_window && view->_superview) view = view->_superview;
    return view;
}

NSArray<NSView *> *_CRTrackingViews(void) {
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
    for (NSUInteger i = g_trackingViews.count; i > 0; i--) {
        NSView *view = g_trackingViews[i - 1]->view;
        if (!view) {
            [g_trackingViews removeObjectAtIndex:i - 1];
            continue;
        }
        NSInteger depth = 0;
        for (NSView *v = view->_superview; v; v = v->_superview) depth++;
        NSUInteger at = 0;
        while (at < views.count && depths[at].integerValue < depth) at++;
        [views insertObject:view atIndex:at];
        [depths insertObject:@(depth) atIndex:at];
    }
    return views;
}

/* --- Cursor rects --- */

- (void)resetCursorRects {}

- (void)discardCursorRects {
    [_cursorRects removeAllObjects];
}

/* The cursor rects as they are now: made again (discard, then -resetCursorRects) if they were never made, were
   invalidated, or the view's size, position, window or hidden state changed since. Done when a pointer position asks
   for them, so a view which is never under the pointer costs nothing, and no timer is needed. */
- (NSArray *)_currentCursorRects {
    if (_cursorRectsBuilding) return _cursorRects;
    NSRect b = self.bounds;
    NSRect stamp = NSMakeRect(_frame.origin.x, _frame.origin.y, b.size.width, b.size.height);
    NSWindow *window = self.window;
    if (!_cursorRectsValid || !NSEqualRects(stamp, _cursorRectsStamp) || _hidden != _cursorRectsStampHidden ||
        window != _cursorRectsStampWindow) {
        _cursorRectsBuilding = YES;
        [self discardCursorRects];
        [self resetCursorRects];
        _cursorRectsBuilding = NO;
        _cursorRectsValid = YES;
        _cursorRectsStamp = stamp;
        _cursorRectsStampHidden = _hidden;
        _cursorRectsStampWindow = window;
    }
    return _cursorRects;
}

- (void)addCursorRect:(NSRect)rect cursor:(NSCursor *)cursor {
    if (!cursor || rect.size.width <= 0 || rect.size.height <= 0) return;
    [self _currentCursorRects]; /* rects the view has now are not lost by the first lookup */
    if (!_cursorRects) _cursorRects = [NSMutableArray array];
    _CRCursorRect *entry = [[_CRCursorRect alloc] init];
    entry->rect = rect;
    entry->cursor = cursor;
    [_cursorRects addObject:entry];
}

- (void)removeCursorRect:(NSRect)rect cursor:(NSCursor *)cursor {
    for (NSInteger i = (NSInteger)_cursorRects.count - 1; i >= 0; i--) {
        _CRCursorRect *entry = _cursorRects[(NSUInteger)i];
        if (entry->cursor == cursor && NSEqualRects(entry->rect, rect)) {
            [_cursorRects removeObjectAtIndex:(NSUInteger)i];
            return;
        }
    }
}

/* As in AppKit the view's cursor rects decide where there are any, else the next responder is asked */
- (void)cursorUpdate:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    for (_CRCursorRect *entry in [self _currentCursorRects]) {
        if (NSPointInRect(local, entry->rect)) return;
    }
    [super cursorUpdate:event];
}

/* The cursor of the topmost rect at a point given in the superview's coordinates (as for -hitTest:): the subviews, last
   (topmost) first, then the cursor which was set in -cursorUpdate: for an area of the view the pointer is in, then the
   view's own rects, the one added last first */
- (NSCursor *)_cursorAtPoint:(NSPoint)point {
    NSPoint local;
    if (![self _getLocalPoint:&local fromSuperviewPoint:point]) return nil;
    for (NSInteger i = (NSInteger)_subviews.count - 1; i >= 0; i--) {
        NSCursor *cursor = [_subviews[(NSUInteger)i] _cursorAtPoint:local];
        if (cursor) return cursor;
    }
    for (NSTrackingArea *area in _trackingAreas.reverseObjectEnumerator) {
        if (area->_pointerInside && area->_cursor) return area->_cursor;
    }
    NSArray *rects = [self _currentCursorRects];
    for (NSInteger i = (NSInteger)rects.count - 1; i >= 0; i--) {
        _CRCursorRect *entry = rects[(NSUInteger)i];
        if (NSPointInRect(local, entry->rect)) return entry->cursor;
    }
    return nil;
}

- (NSAppearance *)effectiveAppearance {
    return [NSAppearance currentAppearance];
}
- (id)bitmapImageRepForCachingDisplayInRect:(NSRect)rect {
    return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                   pixelsWide:(NSInteger)(rect.size.width > 1 ? rect.size.width : 1)
                                                   pixelsHigh:(NSInteger)(rect.size.height > 1 ? rect.size.height : 1)
                                                bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                               colorSpaceName:@"NSCalibratedRGBColorSpace"
                                                  bytesPerRow:0 bitsPerPixel:32];
}
- (void)cacheDisplayInRect:(NSRect)rect toBitmapImageRep:(id)bitmapImageRep {
    (void)rect; (void)bitmapImageRep;
}
- (void)scrollPoint:(NSPoint)point { [self.enclosingScrollView _crScrollPoint:point inView:self]; }

/* From the outside to the inside: what shows of the superview, cut to this view if it clips (measured on macOS). The
   content view, and a view which the window shows beside it, is cut to its bounds in any case: there is nothing else. */
- (NSRect)visibleRect {
    if (self.isHiddenOrHasHiddenAncestor) return NSZeroRect;
    NSView *above = _window ? nil : self.superview;
    BOOL limited = self.window != nil;
    NSRect visible = NSMakeRect(-DBL_MAX / 2, -DBL_MAX / 2, DBL_MAX, DBL_MAX);
    if (above) {
        NSRect shown = above.visibleRect;
        if (NSIsEmptyRect(shown)) return NSZeroRect;
        if (shown.size.width < DBL_MAX) visible = [self convertRect:shown fromView:above];
    }
    return (limited && !above) || self.clipsToBounds ? NSIntersectionRect(visible, self.bounds) : visible;
}

- (BOOL)clipsToBounds { return _layer ? _layer.masksToBounds : _clipsToBounds; }
- (void)setClipsToBounds:(BOOL)clipsToBounds {
    if (self.clipsToBounds == clipsToBounds) return;
    _clipsToBounds = clipsToBounds;
    _layer.masksToBounds = clipsToBounds;
    [self setNeedsDisplay:YES];
}

- (NSRect)_crShownRect {
    NSScrollView *scroll = self.enclosingScrollView;
    if (!scroll || !scroll.documentView) return self.bounds;
    NSRect shown = [self convertRect:scroll.documentVisibleRect fromView:scroll.documentView];
    NSRect bounds = self.bounds;
    CGFloat x = fmax(shown.origin.x, bounds.origin.x), y = fmax(shown.origin.y, bounds.origin.y);
    CGFloat right = fmin(NSMaxX(shown), NSMaxX(bounds)), bottom = fmin(NSMaxY(shown), NSMaxY(bounds));
    if (right <= x || bottom <= y) return NSZeroRect;
    return NSMakeRect(x, y, right - x, bottom - y);
}

- (BOOL)scrollRectToVisible:(NSRect)rect {
    NSScrollView *scroll = self.enclosingScrollView;
    if (!scroll || !scroll.documentView) return NO;
    /* in the document's coordinates, where documentVisibleRect is */
    NSView *document = scroll.documentView;
    NSRect target = [document convertRect:rect fromView:self];
    NSRect shown = scroll.documentVisibleRect;
    NSPoint origin = shown.origin;
    if (target.origin.x < shown.origin.x) origin.x = target.origin.x;
    else if (NSMaxX(target) > NSMaxX(shown)) origin.x = fmin(target.origin.x, NSMaxX(target) - shown.size.width);
    CGFloat header = [scroll _tableHeaderHeight]; /* what is under the header of a table is not visible */
    if (target.origin.y < shown.origin.y + header) origin.y = target.origin.y - header;
    else if (NSMaxY(target) > NSMaxY(shown)) origin.y = fmin(target.origin.y, NSMaxY(target) - shown.size.height);
    if (origin.x == shown.origin.x && origin.y == shown.origin.y) return NO;
    /* (the point which is scrolled to is at the top of what shows in a flipped clip view) */
    if (scroll.contentView.isFlipped && !document.isFlipped) origin.y += shown.size.height;
    [document scrollPoint:origin];
    NSRect now = scroll.documentVisibleRect;
    return now.origin.x != shown.origin.x || now.origin.y != shown.origin.y;
}
- (instancetype)animator { return _CRAnimatorOf(self); }
- (id)animationForKey:(NSAnimatablePropertyKey)key {
    return self.animations[key] ?: [[self class] defaultAnimationForKey:key];
}
+ (id)defaultAnimationForKey:(NSAnimatablePropertyKey)key {
    if (![key isEqualToString:@"frameOrigin"] && ![key isEqualToString:@"frameSize"]) return nil;
    CABasicAnimation *animation = [CABasicAnimation animation];
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionDefault];
    return animation;
}
- (BOOL)isFlipped { return NO; }

/* --- Coordinate spaces ---
   A view's own space has its origin at the bottom left, or at the top left if the view is flipped. The window
   space (a nil view) is the content area with the origin at the bottom left. A peer's space is always top left.
   Conversions go through the peers and the frames which are ahead of them (_cr_convert_between). */

/* The view with a peer that defines a space and whether that space has Y pointing down; nil is the window's content */
static BOOL _cr_space(NSView *view, NSView *context, NSView *__strong *place, BOOL *flipped) {
    NSView *above = [view isKindOfClass:[NSClipView class]] ? view->_superview : nil;
    if ([above isKindOfClass:[NSScrollView class]] && [(NSScrollView *)above contentView] == view &&
        [(NSScrollView *)above documentView]) {
        /* a clip view has no widget of its own: its space is that of the document */
        *place = [(NSScrollView *)above documentView];
        *flipped = [*place isFlipped] || [view isFlipped];
    } else {
        *place = view ?: context.window.contentView;
        *flipped = [view isFlipped];
    }
    return *place && (*place)->_peer;
}

static NSPoint _cr_convert_point(NSView *from, NSView *to, NSPoint p) {
    NSView *fromPlace = nil, *toPlace = nil, *context = from ? from : to;
    BOOL fromFlipped = NO, toFlipped = NO;
    if (!_cr_space(from, context, &fromPlace, &fromFlipped) || !_cr_space(to, context, &toPlace, &toFlipped)) return p;
    NSPoint converted = p;
    return _cr_convert_between(fromPlace, fromFlipped, toPlace, toFlipped, &converted) ? converted : p;
}

static NSRect _cr_convert_rect(NSView *from, NSView *to, NSRect r) {
    NSPoint a = _cr_convert_point(from, to, NSMakePoint(NSMinX(r), NSMinY(r)));
    NSPoint b = _cr_convert_point(from, to, NSMakePoint(NSMaxX(r), NSMaxY(r)));
    return NSMakeRect(fmin(a.x, b.x), fmin(a.y, b.y), fabs(b.x - a.x), fabs(b.y - a.y));
}

- (NSPoint)convertPoint:(NSPoint)point toView:(NSView *)view {
    return _cr_convert_point(self, view, point);
}

- (NSPoint)convertPoint:(NSPoint)point fromView:(NSView *)view {
    return _cr_convert_point(view, self, point);
}

- (NSRect)convertRect:(NSRect)rect fromView:(NSView *)view {
    return _cr_convert_rect(view, self, rect);
}

- (NSRect)convertRect:(NSRect)rect toView:(NSView *)view {
    return _cr_convert_rect(self, view, rect);
}

/* The scale of the window the view is in, that of the main screen when it is in none */
- (CGFloat)_backingScale {
    NSWindow *win = self.window;
    return win ? [win backingScaleFactor] : [[NSScreen mainScreen] backingScaleFactor];
}

- (NSSize)convertSizeToBacking:(NSSize)size {
    CGFloat s = [self _backingScale];
    return NSMakeSize(size.width * s, size.height * s);
}

- (NSSize)convertSizeFromBacking:(NSSize)size {
    CGFloat s = [self _backingScale];
    return NSMakeSize(size.width / s, size.height / s);
}

- (NSPoint)convertPointToBacking:(NSPoint)point {
    CGFloat s = [self _backingScale];
    return NSMakePoint(point.x * s, point.y * s);
}

- (NSPoint)convertPointFromBacking:(NSPoint)point {
    CGFloat s = [self _backingScale];
    return NSMakePoint(point.x / s, point.y / s);
}

- (NSRect)convertRectToBacking:(NSRect)rect {
    CGFloat s = [self _backingScale];
    return NSMakeRect(rect.origin.x * s, rect.origin.y * s, rect.size.width * s, rect.size.height * s);
}

- (NSRect)convertRectFromBacking:(NSRect)rect {
    CGFloat s = [self _backingScale];
    return NSMakeRect(rect.origin.x / s, rect.origin.y / s, rect.size.width / s, rect.size.height / s);
}

/* --- Frame and bounds --- */

- (NSRect)frame { return _frame; }
- (void)_postFrameChangeFrom:(NSRect)old {
    if (!NSEqualSizes(old.size, _frame.size)) _needsLayout = YES;
    if (_framePostsHeld == 0 && _postsFrameChangedNotifications && !NSEqualRects(old, _frame)) {
        [NSNotificationCenter.defaultCenter postNotificationName:NSViewFrameDidChangeNotification object:self];
    }
}
/* As AppKit (measured): setFrame: sets the origin with -setFrameOrigin: and the size with -setFrameSize:, both for every
   frame, also when one of them or both stay as they are, so that a subclass which overrides one of them hears of every
   frame; the frame's notification is posted once, and only for a change */
- (void)setFrame:(NSRect)frame {
    NSRect old = _frame;
    BOOL within = _inSetFrame;
    _framePostsHeld++;
    _inSetFrame = YES;
    [self setFrameOrigin:frame.origin];
    [self setFrameSize:frame.size];
    _inSetFrame = within;
    _framePostsHeld--;
    [self _postFrameChangeFrom:old];
    if (!_frameFromLayout) _CRAnimationValueWasSet(self, @"frame");
}

/* The design frame (the basis of the autoresizing mask, relative to the superview's design size) of a frame which the
   program sets. The layout gives the superview of a view which its mask places a size of its own, and the view its
   share of the difference to the superview's design size: that share is taken out here, else it would be applied a
   second time (in AppKit the frame is just the frame). */
- (NSRect)_designFrameForFrame:(NSRect)frame {
    NSView *sv = _superview;
    if (!sv || !self.translatesAutoresizingMaskIntoConstraints || !sv.autoresizesSubviews) return frame;
    if ([sv isKindOfClass:[NSStackView class]] || [sv isKindOfClass:[NSGridView class]]) return frame;
    if ([sv isKindOfClass:[NSScrollView class]]) return frame; /* (the mask of a document: NSScrollView.m) */
    if (!sv->_peer || _crb_view_has_custom_layout(sv->_peer)) return frame;
    if (frame.size.width <= 0.0 && frame.size.height <= 0.0) return frame; /* (nothing places it) */
    return _CRFrameAutoresized(frame, self.autoresizingMask, sv->_frame.size, sv->_designFrame.size);
}

/* The view was added to its superview. As in AppKit the frame it has (in the superview it came from its autoresizing mask
   may have made it another one than the program gave it) is its frame in this superview as it is now, which the layout
   may have made larger or smaller than its design size. */
- (void)_takeFrameIntoSuperview {
    /* a view which constraints, a stack or a split view place, or which never had a frame of its own: what the layout
       made of it is not what the program asked for */
    NSView *sv = _superview;
    if (!sv || !self.translatesAutoresizingMaskIntoConstraints) return;
    if ([sv isKindOfClass:[NSStackView class]] || [sv isKindOfClass:[NSGridView class]]) return;
    if (!sv->_peer || _crb_view_has_custom_layout(sv->_peer)) return;
    if (_designFrame.size.width <= 0.0 && _designFrame.size.height <= 0.0) return;
    NSSize oldSize = _designFrame.size;
    _designFrame = [self _designFrameForFrame:_frame];
    if (NSEqualSizes(oldSize, _designFrame.size)) return;
    /* the views in it keep their frames as well: their design frames are relative to this one */
    for (NSView *sub in _subviews) {
        if (sub.autoresizingMask != 0) [sub _takeFrameIntoSuperview];
    }
}

/* The one of the two which is not set stays as the program asked for it: _frame is what the layout made of it */
- (void)setFrameSize:(NSSize)newSize {
    NSRect old = _frame;
    if (_frameFromLayout) {
        _frame.size = newSize;
        [self _postFrameChangeFrom:old];
        return;
    }
    if (_inSetFrame && NSEqualSizes(newSize, _frame.size)) {
        _CRAnimationValueWasSet(self, @"frameSize");
        return;
    }
    NSSize oldSize = _designFrame.size;
    NSRect design = [self _designFrameForFrame:NSMakeRect(_frame.origin.x, _frame.origin.y, newSize.width, newSize.height)];
    _frame.size = newSize;
    _designFrame.size = design.size;
    _sizeAheadOfPeer = YES;
    [self _autoresizeSubviewsFromSize:oldSize];
    [self _placeAgain];
    if ([_superview isKindOfClass:[NSScrollView class]] && [(NSScrollView *)_superview documentView] == self) {
        [(NSScrollView *)_superview _documentGotFrame];
    }
    [self _postFrameChangeFrom:old];
    _CRAnimationValueWasSet(self, @"frameSize");
}
- (void)setFrameOrigin:(NSPoint)newOrigin {
    NSRect old = _frame;
    if (_frameFromLayout) {
        _frame.origin = newOrigin;
        [self _postFrameChangeFrom:old];
        return;
    }
    if (_inSetFrame && NSEqualPoints(newOrigin, _frame.origin)) {
        _CRAnimationValueWasSet(self, @"frameOrigin");
        return;
    }
    NSRect design = [self _designFrameForFrame:NSMakeRect(newOrigin.x, newOrigin.y, _frame.size.width, _frame.size.height)];
    _frame.origin = newOrigin;
    _designFrame.origin = design.origin;
    _originAheadOfPeer = YES;
    [self _placeAgain];
    [self _postFrameChangeFrom:old];
    _CRAnimationValueWasSet(self, @"frameOrigin");
}

/* --- What an animation asks of the view (_CRAnimation.h) --- */

static BOOL _cr_is_frame_key(NSString *key) {
    return [key isEqualToString:@"frameOrigin"] || [key isEqualToString:@"frameSize"] || [key isEqualToString:@"frame"];
}

- (id)_crAnimatedValueForKey:(NSString *)key {
    if ([key isEqualToString:@"frameOrigin"]) return [NSValue valueWithPoint:self.frame.origin];
    if ([key isEqualToString:@"frameSize"]) return [NSValue valueWithSize:self.frame.size];
    return [super _crAnimatedValueForKey:key];
}

- (void)_crSetAnimatedValue:(id)value forKey:(NSString *)key {
    if ([key isEqualToString:@"frameOrigin"]) [self setFrameOrigin:[value pointValue]];
    else if ([key isEqualToString:@"frameSize"]) [self setFrameSize:[value sizeValue]];
    else [super _crSetAnimatedValue:value forKey:key];
}

/* (the layout may round a frame, or give the view another one) */
- (BOOL)_crTellsOfNewValueForKey:(NSString *)key { return _cr_is_frame_key(key); }

- (BOOL)_crShowsAnimationOfKey:(NSString *)key { return !_cr_is_frame_key(key) || _CRViewIsShown(self); }

- (void)setAutoresizingMask:(NSUInteger)mask {
    if (_autoresizingMask == mask) return;
    _autoresizingMask = mask;
    [self _documentChanged];
}

- (void)setTranslatesAutoresizingMaskIntoConstraints:(BOOL)flag {
    if (_translatesAutoresizingMaskIntoConstraints == flag) return;
    _translatesAutoresizingMaskIntoConstraints = flag;
    [self _documentChanged];
}

/* Active constraints refer to the view (they belong to the view itself or to one around it) */
static BOOL _cr_has_constraints(NSView *view) {
    for (NSView *owner = view; owner; owner = owner->_superview) {
        for (NSLayoutConstraint *c in owner->_layoutConstraints) {
            if (c->_firstView == view || c->_secondView == view) return YES;
        }
    }
    return NO;
}

/* A view which only its frame places, with nothing in it: a new frame changes no other view, so the widget gets its place
   at once, and no layout is made. (A program moves such a view with every step of a scroll or of a drag; a layout, on
   Windows one of the whole window, would take longer than the painting.) NO: the layout has to place it. */
- (BOOL)_placeAlone {
    NSView *sv = _superview;
    if (_hidden || !_hasSolvedLayout || _subviews.count > 0 || !self.translatesAutoresizingMaskIntoConstraints) return NO;
    if (!_crb_view_hosts_subviews(_peer) || _crb_view_has_custom_layout(_peer)) return NO; /* (a control has a least size) */
    if (_crb_view_has_custom_layout(sv->_peer) || _crb_view_parent(_peer) != sv->_peer) return NO;
    if ([sv isKindOfClass:[NSStackView class]] || [sv isKindOfClass:[NSGridView class]]) return NO;
    if (sv->_sizeAheadOfPeer) return NO; /* a layout is under way, or has still to come */
    NSRect f = _frame;
    if (f.size.width < 1.0 || f.size.height < 1.0 || f.origin.x != floor(f.origin.x) || f.origin.y != floor(f.origin.y) ||
        f.size.width != floor(f.size.width) || f.size.height != floor(f.size.height)) {
        return NO; /* (the layout rounds it) */
    }
    NSEdgeInsets insets = self.alignmentRectInsets;
    if (insets.left != 0.0 || insets.right != 0.0 || insets.top != 0.0 || insets.bottom != 0.0) return NO;
    NSSize own = [self _layoutIntrinsicContentSize];
    if (own.width > 0.0 || own.height > 0.0 || _cr_has_constraints(self)) return NO;
    /* what the layout would find (the superview's next allocation takes it from here) */
    _solvedX = (int)f.origin.x;
    _solvedY = (int)(sv.isFlipped ? f.origin.y : _cr_own_size(sv).height - NSMaxY(f));
    _solvedW = (int)f.size.width;
    _solvedH = (int)f.size.height;
    _sizeAheadOfPeer = NO;
    _originAheadOfPeer = NO;
    _crb_view_place(_peer, _solvedX, _solvedY, _solvedW, _solvedH);
    return YES;
}

/* The program changed the frame: the superview's widget places it again */
- (void)_placeAgain {
    CRViewPeer parent = _superview ? _superview->_peer : NULL;
    if (!_crb_view_hosts_subviews(parent)) return;
    if ([self _placeAlone]) return;
    _crb_view_queue_place(parent);
    _CRViewLayoutAsked();
    if (_crb_view_has_layout_inside(parent)) return; /* (a row, which places its cells itself) */
    /* below the root of a layout the places come from the root's solution, so that is made again too */
    CRViewPeer outer = _crb_view_parent(parent);
    if (outer && _crb_view_hosts_subviews(outer) && !_crb_view_has_custom_layout(outer)) {
        [_superview _invalidateAutoLayout];
    }
}

/* As AppKit, the bounds follow a new frame size at once, not only when the layout has given the widget that size */
- (NSRect)bounds {
    NSSize size = _cr_own_size(self);
    return NSMakeRect(0.0, 0.0, size.width, size.height);
}

- (void)layout {}

/* Calls -layout of the views which need it, the outer ones first, also of hidden ones. As in AppKit a view which says in its
   own -layout that it needs one gets no second. YES: one of them has a -layout of its own, which may have changed others. */
static BOOL _cr_lay_out_what_needs(NSView *view) {
    BOOL called = NO;
    if (view.needsLayout) {
        view.needsLayout = NO;
        if (class_getMethodImplementation(object_getClass(view), @selector(layout)) !=
            class_getMethodImplementation([NSView class], @selector(layout))) {
            [view layout];
            view.needsLayout = NO;
            called = YES;
        }
    }
    for (NSView *sub in [view _viewsBelow]) {
        if (_cr_lay_out_what_needs(sub)) called = YES;
    }
    return called;
}

/* As in AppKit (measured): afterwards the views below have the frames which their constraints, masks and containers give
   them in the size this view has, and -layout was called for this view and those below which need it: new ones, those
   with another size, and those which the program marked. What a -layout changed is laid out too. */
- (void)layoutSubtreeIfNeeded {
    for (int pass = 0; pass < 10; pass++) {
        [self _layoutFramesBelow];
        if (!_cr_lay_out_what_needs(self)) return;
    }
}

/* --- Display --- */

- (void)setNeedsDisplay:(BOOL)flag {
    _needsDisplay = flag;
    if (flag && _peer) {
        _crb_view_invalidate(_peer);
    }
}

- (void)setNeedsDisplayInRect:(NSRect)invalidRect {
    if (!_peer) {
        [self setNeedsDisplay:YES];
        return;
    }
    /* only this part is painted again (where the backend can); what lies outside of the view is nothing to paint */
    NSRect bounds = [self bounds];
    CGFloat left = fmax(NSMinX(invalidRect), NSMinX(bounds));
    CGFloat right = fmin(NSMaxX(invalidRect), NSMaxX(bounds));
    CGFloat upper = fmax(NSMinY(invalidRect), NSMinY(bounds));
    CGFloat lower = fmin(NSMaxY(invalidRect), NSMaxY(bounds));
    if (right <= left || lower <= upper) {
        return;
    }
    NSRect part = NSMakeRect (left, upper, right - left, lower - upper);
    _needsDisplay = YES;
    /* the widget's space has its origin at the top left */
    CGFloat top = [self isFlipped] ? part.origin.y : bounds.size.height - NSMaxY(part);
    _crb_view_invalidate_rect(_peer, part.origin.x, top, part.size.width, part.size.height);
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
}

- (BOOL)wantsLayer {
    return _wantsLayer;
}

- (void)setWantsLayer:(BOOL)wantsLayer {
    _wantsLayer = wantsLayer;
    [self _makeWantedLayer];
}

/* The view's own layer if it wants one and has none: when it says so, and when it is painted after the program removed
   the layer */
- (void)_makeWantedLayer {
    if (!_wantsLayer || _layer) return;
    _layer = [self makeBackingLayer];
    if (_layer) {
        _layer.frame = _frame;
        _layer.bounds = [self bounds];
        if (_clipsToBounds) _layer.masksToBounds = YES;
        [_layer _setHostView:self];
        [self _layerOpacityChanged];
    }
}

- (CALayer *)layer {
    return _layer;
}

- (void)setLayer:(CALayer *)layer {
    /* (the layer which the view has already stays what it is, also when that is the view's own) */
    if (layer != _layer) {
        _layerIsSet = layer != nil;
        /* as in AppKit the new layer of a view which clips does so too, and the view goes on without one */
        _clipsToBounds = self.clipsToBounds;
        if (_clipsToBounds) layer.masksToBounds = YES;
    }
    _layer = layer;
    [_layer _setHostView:self];
    [self _layerOpacityChanged];
    [self setNeedsDisplay:YES];
}

/* The layer fades the view with all that is in it: that is the peer's to do (also for a new peer of the view) */
- (void)_layerOpacityChanged {
    if (_peer) _crb_view_set_opacity(_peer, _CRViewLayerOpacity(self));
}

- (CALayer *)makeBackingLayer {
    return [CALayer layer];
}

- (void)viewDidChangeBackingProperties {
    /* Default no-op; subclasses override to update backing scale / drawableSize. Sent when the view comes into a window
       and when the scale factor of its window changes. */
}

/* --- Drag and drop --- */

- (NSArray<NSPasteboardType> *)registeredDraggedTypes {
    return _registeredDraggedTypes ? [_registeredDraggedTypes copy] : @[];
}

- (void)registerForDraggedTypes:(NSArray<NSPasteboardType> *)newTypes {
    [self unregisterDraggedTypes];
    _registeredDraggedTypes = newTypes ? [newTypes copy] : @[];
    if (!_peer || _registeredDraggedTypes.count == 0) return;
    _crb_view_register_drag_types(_peer, (__bridge void *)self, _registeredDraggedTypes);
}

- (void)unregisterDraggedTypes {
    if (_peer) _crb_view_unregister_drag_types(_peer);
    _registeredDraggedTypes = nil;
}

- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items
                                               event:(NSEvent *)event
                                              source:(id<NSDraggingSource>)source {
    return [self _beginDraggingSessionWithItems:items event:event source:source willBegin:nil];
}

- (NSDraggingSession *)_beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items
                                                event:(NSEvent *)event
                                               source:(id<NSDraggingSource>)source
                                            willBegin:(void (^)(NSDraggingSession *))willBegin {
    NSDraggingSession *session = [[NSDraggingSession alloc] init];
    [session _crSetItems:items];
    if (willBegin) {
        __weak NSDraggingSession *weak = session;
        [session _crSetWillBegin:^{ NSDraggingSession *s = weak; if (s) willBegin(s); }];
    }
    if (event) {
        session.draggingLocation = event.locationInWindow;
    }
    NSPasteboard *pb = session.draggingPasteboard;
    [pb clearContents];
    NSMutableArray *writers = [NSMutableArray array];
    for (NSDraggingItem *di in items) {
        if (di.item) [writers addObject:di.item];
    }
    if (writers.count > 0) {
        [pb writeObjects:writers];
    }
    session.draggingSource = source;
    [self _startDragForSession:session source:source items:items event:event];
    return session;
}

- (void)_startDragForSession:(NSDraggingSession *)session source:(id<NSDraggingSource>)source
                       items:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event {
    /* the source hears that the session begins, and may still change the pictures, before the picture is made */
    [session _crRunWillBegin];
    _CRTrackingDragBegins();
    _crb_view_begin_drag(self, session, items, event, source);
}

@end

/* What the source allows for a context; a source which does not say allows copying outside of the application */
NSDragOperation _CRDragSourceMask(id source, NSDraggingSession *session, NSDraggingContext context) {
    if ([source respondsToSelector:@selector(draggingSession:sourceOperationMaskForDraggingContext:)]) {
        return [source draggingSession:session sourceOperationMaskForDraggingContext:context];
    }
    return context == NSDraggingContextWithinApplication ? (NSDragOperationCopy | NSDragOperationMove) : NSDragOperationCopy;
}

/* --- Painting --- */

BOOL _CRViewNeedsDraw(NSView *view, BOOL hasDraw, int width, int height) {
    [view _makeWantedLayer];
    CALayer *rootLayer = view ? view.layer : nil;
    return view && (hasDraw || rootLayer) && width > 0 && height > 0 && _CRViewLayerOpacity(view) > 0.0;
}

CGFloat _CRViewLayerOpacity(NSView *view) {
    CALayer *layer = view.layer;
    if (!layer) return 1.0;
    return layer.hidden ? 0.0 : fmin(fmax(layer.opacity, 0.0), 1.0);
}

BOOL _CRViewLayerClipsSubviews(NSView *view, int width, int height, CGFloat *radius) {
    if (!view.clipsToBounds) return NO;
    CALayer *layer = view.layer;
    *radius = fmin(fmax(layer.cornerRadius, 0.0), fmin(width, height) / 2.0);
    return YES;
}

void _CRViewClipToLayer(NSView *view, CGContextRef c, int width, int height) {
    CGFloat radius;
    if (!view.layer || !_CRViewLayerClipsSubviews(view, width, height, &radius)) return;
    _CRContextAddRoundedRect(c, width, height, radius);
    CGContextClip(c);
}

static NSRect _CRRectIntersection(NSRect a, NSRect b) {
    CGFloat left = fmax(a.origin.x, b.origin.x), top = fmax(a.origin.y, b.origin.y);
    CGFloat right = fmin(NSMaxX(a), NSMaxX(b)), bottom = fmin(NSMaxY(a), NSMaxY(b));
    if (right <= left || bottom <= top) return NSZeroRect;
    return NSMakeRect(left, top, right - left, bottom - top);
}

/* The part of the view which the paint needs, in the view's coordinates (the context has them now): the clip of the
   context (what the toolkit exposed). A view like a table with 100,000 rows draws only the rows in it. Where the clip
   is the whole view (the toolkit records all of it), the paint is limited to what shows of the view in its scroll
   view; where the toolkit keeps what is drawn around what shows (to scroll with it), the clip is painted whole, also
   the parts of it which do not show yet: they show after the next scroll without another paint.
   In whole points: the clip can be on pixels between them (a scale of 125 %), and a program may count in integers. */
static NSRect _CRViewDirtyRect(NSView *view, CGContextRef c, int width, int height) {
    NSRect dirty = NSMakeRect(0.0, 0.0, (CGFloat)width, (CGFloat)height);
    dirty = _CRRectIntersection(dirty, NSRectFromCGRect(CGContextGetClipBoundingBox(c)));
    if (!_crb_view_paint_keeps_hidden_parts() && view.enclosingScrollView) {
        dirty = _CRRectIntersection(dirty, [view _crShownRect]);
    }
    CGFloat left = floor(NSMinX(dirty)), top = floor(NSMinY(dirty));
    return NSMakeRect(left, top, ceil(NSMaxX(dirty)) - left, ceil(NSMaxY(dirty)) - top);
}

void _CRViewDraw(NSView *view, BOOL hasDraw, CGContextRef c, int width, int height) {
    if (!view) return;
    /* as in AppKit a view with a layer which the program set shows that layer, and drawRect: is not called */
    void (^draw)(void) = !hasDraw || view->_layerIsSet ? nil : ^{
        _CRGraphicsContextPush(c, (CGFloat)height, [view isFlipped]);
        [view drawRect:_CRViewDirtyRect(view, c, width, height)];
        _CRGraphicsContextPop();
    };
    CALayer *rootLayer = view.layer;
    /* what drawRect: draws is a part of the layer: over its background, under its sublayers */
    if (rootLayer) _CRViewPaintLayersUnderSubviews(view, rootLayer, c, width, height, draw);
    else if (draw) draw();
}

BOOL _CRViewHasBorder(NSView *view, int width, int height) {
    CALayer *layer = view.layer;
    return layer.borderWidth > 0.0 && layer.borderColor && _CRViewNeedsDraw(view, NO, width, height);
}

void _CRViewDrawBorder(NSView *view, CGContextRef c, int width, int height) {
    if (_CRViewHasBorder(view, width, height)) _CRViewPaintLayerBorder(view, view.layer, c, width, height);
}

BOOL _CRViewHasShadow(NSView *view, int width, int height, CGRect *rect) {
    CALayer *layer = view.layer;
    if (!layer || width <= 0 || height <= 0 || _CRViewLayerOpacity(view) <= 0.0) return NO;
    *rect = _CRViewLayerShadowRect(view, layer, width, height);
    return rect->size.width > 0.0 && rect->size.height > 0.0;
}

void _CRViewDrawShadow(NSView *view, CGContextRef c, int width, int height) {
    CGRect rect;
    if (_CRViewHasShadow(view, width, height, &rect)) _CRViewPaintLayerShadow(view, view.layer, c, width, height);
}

/* --- Which views take the keyboard focus by themselves ---
   A click, as in AppKit: it gives the focus only to a view whose class says it accepts the first responder (NSView's
   default is no), so text fields, tables and text views take it, and push-type controls (buttons, check boxes, radio
   buttons, popup buttons, segmented controls, sliders, color wells) leave it where it is. A program opts a control in
   with a subclass which overrides -acceptsFirstResponder. The first focus of a window goes to no push control either.
   Tab, as on the systems this runs on: it stops at the push controls too (macOS does so only with "Keyboard
   navigation", which is off by default), except at those which refuse the first responder and at the buttons of a
   toolbar. -makeFirstResponder: works for every view. */

/* The view's class has an -acceptsFirstResponder of its own, not NSResponder's */
static BOOL _cr_view_says_about_focus(NSView *view) {
    SEL sel = @selector(acceptsFirstResponder);
    return class_getMethodImplementation(object_getClass(view), sel) !=
           class_getMethodImplementation([NSResponder class], sel);
}

BOOL _CRViewAcceptsFocusByItself(NSView *view) {
    if (!_cr_view_says_about_focus(view)) return NO;
    return !view.refusesFirstResponder && [view acceptsFirstResponder];
}

/* What AppKit gives the focus to when a window is first shown and the program named nothing: a table, a text the user
   can select or edit, and a view whose class says it accepts the first responder; not a button or other control which
   needs "full keyboard access" */
BOOL _CRViewIsKeyViewCandidate(NSView *view) {
    if (view.hidden || view.refusesFirstResponder) return NO;
    if ([view isKindOfClass:[NSTableView class]]) return ((NSTableView *)view).tableColumns.count > 0;
    if ([view isKindOfClass:[NSTextField class]]) {
        NSTextField *field = (NSTextField *)view;
        return field.enabled && (field.editable || field.selectable);
    }
    if ([view isKindOfClass:[NSTextView class]]) {
        NSTextView *text = (NSTextView *)view;
        return text.editable || text.selectable;
    }
    return _cr_view_says_about_focus(view) && [view acceptsFirstResponder];
}

BOOL _CRViewIsTabStop(NSView *view) {
    /* every view with a peer can take the keyboard focus (-makeFirstResponder:), but only the views of a class which
       says it accepts the first responder are in the Tab chain (AppKit's NSView says no) */
    if (!view || !_cr_view_says_about_focus(view)) return NO;
    return [view acceptsFirstResponder] ? YES : NO;
}

BOOL _CRViewIsPushControl(NSView *view) {
    return [view isKindOfClass:[NSButton class]] || [view isKindOfClass:[NSPopUpButton class]] ||
           [view isKindOfClass:[NSSegmentedControl class]] || [view isKindOfClass:[NSSlider class]] ||
           [view isKindOfClass:[NSColorWell class]];
}

BOOL _CRViewIsKeptFromTab(NSView *view) {
    return _CRViewIsPushControl(view) && (view.refusesFirstResponder || _CRToolbarKeepsFromTab(view));
}

BOOL _CRViewUsesArrowKey(NSView *view, CRKey key) {
    BOOL arrow = key == CRKeyUp || key == CRKeyDown || key == CRKeyLeft || key == CRKeyRight;
    if ([view isKindOfClass:[NSButton class]]) return arrow && [(NSButton *)view _changesWithArrowKeys];
    if (!arrow && key != CRKeyHome && key != CRKeyEnd && key != CRKeyPageUp && key != CRKeyPageDown) return NO;
    return [view isKindOfClass:[NSPopUpButton class]] || [view isKindOfClass:[NSSegmentedControl class]] ||
           [view isKindOfClass:[NSSlider class]];
}
