/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSPopover: the content, the behaviour, the delegate calls and the rect it points at, over a popover of the toolkit
 * (backend/_crb_popover.h); no toolkit header or type here.
 */

#import "_CRContainers.h"
#import "_CRView.h"
#import "backend/_crb_app.h"
#import <objc/runtime.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSString *const NSPopoverWillShowNotification = @"NSPopoverWillShowNotification";
NSString *const NSPopoverDidShowNotification = @"NSPopoverDidShowNotification";
NSString *const NSPopoverWillCloseNotification = @"NSPopoverWillCloseNotification";
NSString *const NSPopoverDidCloseNotification = @"NSPopoverDidCloseNotification";

@interface NSViewController (CRPopoverContent)
- (void)_crSetPopover:(NSPopover *)popover;
@end

typedef NS_ENUM(int, _CRPopoverEvent) { _CRPopoverWillShow, _CRPopoverDidShow, _CRPopoverWillClose, _CRPopoverDidClose };

/* Whether only its frame says how large the content is: nothing in it is placed by constraints, or by a stack or a grid.
   (Measured, such views want no room at all, and the popover would be empty.) */
static BOOL _cr_frame_says_size(NSView *content) {
    if (content->_layoutConstraints.count > 0) return NO;
    if (content->_subviews.count == 0) return YES;
    if ([content isKindOfClass:[NSStackView class]] || [content isKindOfClass:[NSGridView class]]) return NO;
    for (NSView *view in content->_subviews) {
        if (!view.translatesAutoresizingMaskIntoConstraints) return NO;
    }
    return YES;
}

/* viewDidAppear or viewDidDisappear for the controllers in the content */
static void _cr_popover_appear(NSView *content, BOOL appear) {
    if (!content) return;
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:content];
    for (NSUInteger i = 0; i < views.count; i++) {
        NSViewController *controller = [views[i] _owningController];
        if (appear) [controller _crDidAppear];
        else [controller _crDidDisappear];
        [views addObjectsFromArray:[views[i] _viewsBelow]];
    }
}

/* The appearance callback of the content's controller which goes with the event, then the delegate's popoverWillShow:
   etc. In the order AppKit has: willShow, viewWillAppear, viewDidAppear, didShow, and the same for closing. */
static void _cr_popover_send(NSPopover *pop, _CRPopoverEvent event) {
    NSViewController *controller = pop.contentViewController;
    /* (the controllers in the content go with it; without a loaded view there is nothing to tell) */
    NSView *content = controller.isViewLoaded ? controller.view : nil;
    switch (event) {
    case _CRPopoverWillShow: break;
    case _CRPopoverDidShow: _cr_popover_appear(content, YES); break;
    case _CRPopoverWillClose: break;
    case _CRPopoverDidClose: _cr_popover_appear(content, NO); break;
    }
    id delegate = pop.delegate;
    SEL sel = NULL;
    NSString *name = nil;
    switch (event) {
    case _CRPopoverWillShow: sel = @selector(popoverWillShow:); name = NSPopoverWillShowNotification; break;
    case _CRPopoverDidShow: sel = @selector(popoverDidShow:); name = NSPopoverDidShowNotification; break;
    case _CRPopoverWillClose: sel = @selector(popoverWillClose:); name = NSPopoverWillCloseNotification; break;
    case _CRPopoverDidClose: sel = @selector(popoverDidClose:); name = NSPopoverDidCloseNotification; break;
    }
    NSNotification *note = [NSNotification notificationWithName:name object:pop];
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:pop];
    if (delegate && [delegate respondsToSelector:sel]) {
        IMP imp = class_getMethodImplementation(object_getClass(delegate), sel);
        if (imp) ((void (*)(id, SEL, NSNotification *))(void *)imp)(delegate, sel, note);
    }
    if (event == _CRPopoverWillShow) _CRViewSubtreeChange(content, YES);
    if (event == _CRPopoverWillClose) _CRViewSubtreeChange(content, NO);
}

@implementation NSPopover {
    CRPopoverPeer _popover;
    BOOL _shown;
    NSPopover *_selfWhileShown;
    __weak NSView *_positioningView;
    __weak NSView *_hostedContent; /* the content which was told that it is in the window (below) */
}

/* As in AppKit the content comes into a window when the popover is shown for the first time, stays there when the popover
   closes, and leaves it for another content, or with the popover. Where the popover has a window of its own the content
   is in a view there, which tells it; else it is in the window of the view which the popover points at. */
- (void)_hostContent:(NSView *)content inWindow:(NSWindow *)window {
    NSView *old = _hostedContent;
    _hostedContent = content && !content->_superview ? content : nil;
    if (old && old != content && !old->_superview) [old _setHostWindow:nil];
    [_hostedContent _setHostWindow:window];
}

/* (with accessors of their own below) */
@synthesize contentSize = _contentSize;
@synthesize positioningRect = _positioningRect;

- (instancetype)init {
    self = [super init];
    if (self) _animates = YES;
    return self;
}

- (BOOL)isShown { return _shown; }

/* The one the program gave (for the popover, else for the content's controller), else that of the content while the
   popover is shown */
- (NSSize)contentSize {
    NSSize size = [self _crExplicitContentSize];
    if (size.width > 0 && size.height > 0) return size;
    return _shown ? _contentViewController.view.frame.size : _contentSize;
}

- (NSSize)_crExplicitContentSize {
    if (_contentSize.width > 0 && _contentSize.height > 0) return _contentSize;
    NSSize preferred = _contentViewController.preferredContentSize;
    return preferred.width > 0 && preferred.height > 0 ? preferred : _contentSize;
}

- (void)setContentSize:(NSSize)size {
    _contentSize = size;
    if (!_shown || size.width <= 0 || size.height <= 0) return;
    CRViewPeer child = [_contentViewController.view _peer];
    if (child) _crb_view_set_size_request(child, (int)size.width, (int)size.height);
    [self _updatePointing];
}

/* As in AppKit, an empty rect reads as the bounds of the view while the popover is shown */
- (NSRect)positioningRect {
    NSView *view = _positioningView;
    if (_shown && view && (_positioningRect.size.width <= 0 || _positioningRect.size.height <= 0)) return view.bounds;
    return _positioningRect;
}

/* The popover was hidden or shown again with its window, and stays shown */
- (void)_peerSetAppeared:(BOOL)appeared {
    NSView *content = _contentViewController.isViewLoaded ? _contentViewController.view : nil;
    _CRViewSubtreeChange(content, appeared);
    _cr_popover_appear(content, appeared);
}

- (void)setBehavior:(NSPopoverBehavior)behavior {
    _behavior = behavior;
    if (_popover) _crb_popover_set_modal(_popover, behavior == NSPopoverBehaviorTransient);
}

- (void)setAnimates:(BOOL)animates {
    _animates = animates;
    if (_popover) _crb_popover_set_animates(_popover, animates);
}

- (void)setPositioningRect:(NSRect)rect {
    _positioningRect = rect;
    if (_shown) [self _updatePointing];
}

/* The rect the popover points at, in the coordinates of the positioning view's widget (an empty positioningRect is the
   bounds of the view; the widget's Y runs down) */
- (void)_updatePointing {
    NSView *view = _positioningView;
    CRViewPeer parent = view ? [view _peer] : NULL;
    if (!_popover || !parent) return;
    NSRect r = _positioningRect;
    if (r.size.width <= 0 || r.size.height <= 0) r = view.bounds;

    int rx = (int)r.origin.x;
    int rw = (int)(r.size.width > 0 ? r.size.width : 1);
    int rh = (int)(r.size.height > 0 ? r.size.height : 1);
    int ry = (int)r.origin.y;
    if (![view isFlipped]) {
        int vw = 0, vh = 0;
        _crb_view_size(parent, &vw, &vh);
        if (vh > 0) ry = vh - ry - rh;
    }
    _crb_popover_point_at(_popover, rx, ry, rw, rh);
}

/* As in AppKit a shown popover stays when the program lets go of it, until it has closed. It goes a moment later: it may
   be closing from an action or an event of a view in it. */
- (void)_setShown:(BOOL)shown {
    _shown = shown;
    NSPopover *last = _selfWhileShown;
    _selfWhileShown = shown ? self : nil;
    if (last && !shown) _crb_app_perform_when_idle(^{ (void)last; });
}

- (void)_peerSetShown:(BOOL)shown {
    [self _setShown:shown];
}

- (void)_peerClosed {
    BOOL was = _shown;
    [self _setShown:NO];
    if (was && _popover) _crb_popover_after_close(_popover);
    if (was) {
        _cr_popover_send(self, _CRPopoverWillClose);
        _cr_popover_send(self, _CRPopoverDidClose);
    }
}

- (void)_peerAnchorChanged {
    if (_shown) [self _updatePointing];
}

- (void)_peerDestroyed {
    BOOL was = _shown;
    if (_popover) _crb_popover_release(_popover);
    _popover = NULL;
    if (was) _cr_popover_send(self, _CRPopoverWillClose);
    [self _setShown:NO];
    if (was) _cr_popover_send(self, _CRPopoverDidClose);
    [self _hostContent:nil inWindow:nil];
}

/* Return presses the button of the content which has it as its key equivalent */
- (BOOL)_peerReturnPressed {
    /* a text field with an action of its own sends it on Return (AppKit: the field editor's Return is the field's,
       the default button has it when the field has no action) */
    NSResponder *focused = _positioningView.window.firstResponder;
    NSView *cv = self.contentViewController.view;
    if ([focused isKindOfClass:[NSTextField class]] && ((NSTextField *)focused).action) {
        for (NSView *v = (NSView *)focused; v; v = v.superview) {
            if (v == cv) return NO;
        }
    }
    for (NSView *sub in cv.subviews) {
        if ([sub isKindOfClass:[NSButton class]] && [((NSButton *)sub).keyEquivalent isEqualToString:@"\r"]) {
            [(NSButton *)sub performClick:nil];
            return YES;
        }
    }
    return NO;
}

- (BOOL)_peerEscapePressed {
    if (self.behavior == NSPopoverBehaviorApplicationDefined) return NO;
    [self performClose:nil];
    return YES;
}

- (void)showRelativeToRect:(NSRect)positioningRect ofView:(NSView *)positioningView preferredEdge:(NSRectEdge)preferredEdge {
    if (!positioningView || !positioningView.window || !_contentViewController) return;
    CRViewPeer parent = [positioningView _peer];
    if (!parent) return;

    NSView *cv = _contentViewController.view;
    CRViewPeer child = cv ? [cv _peer] : NULL;
    if (!child) return;

    /* If the popover's content view uses Auto Layout, the toolkit gets its exact Cassowary fitting size by measuring
       it. Only fall back to frame size when the view has an explicit frame and no constraints. */
    [_contentViewController _crSetPopover:self];
    NSSize sz = cv.frame.size;
    NSSize given = [self _crExplicitContentSize];
    if (given.width > 0 && given.height > 0) {
        _crb_view_set_size_request(child, (int)given.width, (int)given.height);
    } else if (sz.width > 0 && sz.height > 0 && _cr_frame_says_size(cv)) {
        _crb_view_set_size_request(child, (int)sz.width, (int)sz.height);
    }

    BOOL wasShown = _shown;
    if (_popover && _crb_popover_anchor(_popover) != parent) {
        if (wasShown) {
            [self _setShown:NO];
            _cr_popover_send(self, _CRPopoverWillClose);
            _cr_popover_send(self, _CRPopoverDidClose);
            wasShown = NO;
        }
        CRPopoverPeer old = _popover;
        _popover = NULL;
        _crb_popover_destroy(old);
    }
    if (!_popover) {
        _popover = _crb_popover_create(self, parent, _behavior == NSPopoverBehaviorTransient, _animates,
                                       positioningView.window);
    }
    _crb_popover_set_content(_popover, child);
    [self _hostContent:cv inWindow:positioningView.window];

    CRPopoverSide side = CRPopoverSideBottom;
    if (preferredEdge == NSRectEdgeMinX) side = CRPopoverSideLeft;
    else if (preferredEdge == NSRectEdgeMaxX) side = CRPopoverSideRight;
    else if (preferredEdge == NSRectEdgeMinY) side = [positioningView isFlipped] ? CRPopoverSideTop : CRPopoverSideBottom;
    else if (preferredEdge == NSRectEdgeMaxY) side = [positioningView isFlipped] ? CRPopoverSideBottom : CRPopoverSideTop;
    _crb_popover_set_side(_popover, side);

    /* the rect is kept: an empty one is the bounds of the view, which follow the view when it is resized */
    _positioningView = positioningView;
    _positioningRect = positioningRect;
    [self _updatePointing];
    if (!wasShown) _cr_popover_send(self, _CRPopoverWillShow);
    if (_popover) _crb_popover_popup(_popover);
    [self _setShown:YES];
    if (!wasShown) _cr_popover_send(self, _CRPopoverDidShow);
}

- (void)performClose:(id)sender {
    (void)sender;
    if (!_shown) return;
    id delegate = _delegate;
    if ([delegate respondsToSelector:@selector(popoverShouldClose:)] && ![delegate popoverShouldClose:self]) return;
    [self close];
}

- (void)close {
    BOOL was = _shown;
    if (was) _cr_popover_send(self, _CRPopoverWillClose);
    [self _setShown:NO];
    if (_popover) _crb_popover_popdown(_popover);
    if (was) _cr_popover_send(self, _CRPopoverDidClose);
}

- (void)dealloc {
    if (_popover) {
        _crb_popover_destroy(_popover);
        _popover = NULL;
    }
    [self _hostContent:nil inWindow:nil];
}

@end
