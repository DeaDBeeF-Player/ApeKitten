/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRContainers.h: what the shared container code (NSScrollView.m, NSSplitView.m, NSSplitViewController.m,
 * NSTabView.m, NSPopover.m, ...) offers to the backend and to the rest of AppKit, with the segmented control and the
 * color well. No toolkit header and no toolkit type here: what the code needs from the toolkit is in
 * backend/_crb_container.h, _crb_popover.h and _crb_control.h.
 */
#ifndef APEKITTEN_CRCONTAINERS_H
#define APEKITTEN_CRCONTAINERS_H

#import <AppKit/AppKit.h>
#import "_CRControls.h"
#import "backend/_crb_container.h"
#import "backend/_crb_popover.h"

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

/* The pane of an item on its way out of the split view or into it. It keeps its size and moves over the edge, and what it
   leaves goes to the other panes. */
/* NO: it would not be seen, or the pane is between two others */
- (BOOL)_canSlideSubview:(NSView *)view;
/* How much of the pane is outside, 0 to 1: 1 also for a collapsed one */
- (CGFloat)_hiddenPartOfSubview:(NSView *)view;
/* It counts as collapsed only after the end. collapses: where it goes; that is what is saved, at once. */
- (void)_slideSubview:(NSView *)view hiddenPart:(CGFloat)part collapses:(BOOL)collapses;
/* It is no longer on its way; what it is now -_configureSubview:... says */
- (void)_endSlideOfSubview:(NSView *)view;
/* Called when something else is to change the panes: it has to end the slide, where that goes */
- (void)_setSubview:(NSView *)view slideHandler:(void (^)(void))handler;
/* Whether the point (in the split view's own coordinates) is on a divider or on the grab margin around it */
- (BOOL)_dividerGrabsPoint:(NSPoint)point;
@end

/* --- What the peers report --- */

@interface NSSegmentedControl (CRPeerEvents)
- (void)_segmentClicked:(NSInteger)index;
@end

@interface NSColorWell (CRPeerEvents)
- (void)_peerClicked;
@end

@interface NSPopover (CRPeerEvents)
/* The popover is gone: the user dismissed it, the toolkit closed it, or its window was hidden */
- (void)_peerClosed;
/* The same for a moment, the backend shows it again (and says so by setting YES) */
- (void)_peerSetShown:(BOOL)shown;
/* The popover was destroyed with its window */
- (void)_peerDestroyed;
/* The anchor moved or changed its size */
- (void)_peerAnchorChanged;
/* Hidden or shown again along with its window, staying shown: the content's controller is told */
- (void)_peerSetAppeared:(BOOL)appeared;
/* The contentSize the program set, zero if it set none */
- (NSSize)_crExplicitContentSize;
/* Return and Escape in the popover: YES when used up */
- (BOOL)_peerReturnPressed;
- (BOOL)_peerEscapePressed;
@end

#endif /* APEKITTEN_CRCONTAINERS_H */
