/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * viewWillAppear, viewDidAppear, viewWillDisappear and viewDidDisappear of view controllers, as AppKit sends them
 * (measured on macOS): a view appears when it can be seen, which is when it and everything around it is neither hidden
 * nor a collapsed pane, and it is in a window which is shown and not minimized (or is the content of a popover). The
 * code which changes one of these tells of it before and after. No toolkit header or type.
 */

#import "_CRView.h"
#import "_CRWindow.h"
#import "backend/_crb_app.h"

@implementation _CRAppearanceChange
@end

static BOOL _cr_collapsed(NSView *view) {
    NSView *parent = view->_superview;
    return [parent isKindOfClass:[NSSplitView class]] && [(NSSplitView *)parent isSubviewCollapsed:view];
}

BOOL _CRViewHidesInSuperview(NSView *view) {
    return view.isHidden || _cr_collapsed(view);
}

BOOL _CRViewIsShown(NSView *view) {
    for (NSView *v = view; v; v = v->_superview) {
        if (_CRViewHidesInSuperview(v)) return NO;
        if ([[v _owningController] _crIsPresentInPopover]) return YES;
        if (!v->_superview) return [v->_window _crViewsAreShown];
    }
    return NO;
}

/* The controllers of the views in the subtree which can be seen when view can, the outer ones first. view itself is
   taken as it will be: it may still be hidden. */
static void _cr_collect(NSView *view, BOOL root, NSMutableArray<NSViewController *> *out) {
    if (!root && _CRViewHidesInSuperview(view)) return;
    NSViewController *controller = [view _owningController];
    if (controller) [out addObject:controller];
    for (NSView *sub in [view _viewsBelow]) _cr_collect(sub, NO, out);
}

_CRAppearanceChange *_CRViewSubtreeChange(NSView *view, BOOL appearing) {
    if (!view) return nil;
    NSMutableArray<NSViewController *> *controllers = [NSMutableArray array];
    _cr_collect(view, YES, controllers);
    if (!controllers.count) return nil;
    _CRAppearanceChange *change = [[_CRAppearanceChange alloc] init];
    change->controllers = controllers;
    change->appearing = appearing;
    for (NSViewController *controller in controllers) {
        if (appearing) [controller _crWillAppear];
        else [controller _crWillDisappear];
    }
    return change;
}

_CRAppearanceChange *_CRViewShownWillChange(NSView *view, BOOL shown) {
    /* (of the content of a popover only the popover knows when it comes and goes) */
    if (!view || [[view _owningController] _crIsPresentInPopover] || _CRViewIsShown(view) == shown) return nil;
    return _CRViewSubtreeChange(view, shown);
}

void _CRViewShownDidChange(_CRAppearanceChange *change, BOOL innerFirst) {
    if (!change) return;
    NSArray<NSViewController *> *controllers = change->controllers;
    for (NSUInteger i = 0; i < controllers.count; i++) {
        NSViewController *controller = controllers[innerFirst ? controllers.count - 1 - i : i];
        if (change->appearing) [controller _crDidAppear];
        else [controller _crDidDisappear];
    }
}

/* AppKit sends viewDidAppear of a view which was put into a window, or shown there, a turn of the main loop later */
void _CRViewShownDidChangeLater(_CRAppearanceChange *change) {
    if (!change) return;
    if (!change->appearing) {
        _CRViewShownDidChange(change, YES);
        return;
    }
    _crb_app_perform_when_idle(^{
        _CRViewShownDidChange(change, YES);
    });
}
