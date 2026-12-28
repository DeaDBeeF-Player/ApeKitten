/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSSplitView: N panes along one axis, with draggable dividers, laid out by ApeKitten itself over a view peer
 * (backend/_crb_container.h); no toolkit header or type.
 */

#import "_CRContainers.h"
#import "_CRView.h"
#import "_CREvents.h"
#import <math.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface _CRSplitPane : NSObject {
@public
    __weak NSView *view;
    CGFloat size;            /* along the split axis; negative until decided */
    CGFloat chosenSize;      /* what it had when a divider was last placed: resizing the split view starts from it */
    CGFloat laidOutSize;     /* the size from the last layout: another one now was given to the pane since */
    CGFloat minSize;         /* 0: none */
    CGFloat maxSize;         /* 0: none */
    BOOL collapsed;
    BOOL isItem;             /* the pane of an item of an NSSplitViewController */
    void (^collapseHandler)(void); /* set when dragging the pane's divider far enough collapses it */
    void (^expandHandler)(void);   /* the reverse, while the same drag goes on */
    BOOL slides;                   /* on its way out or in: it has its whole size, and the others some of its room */
    BOOL slideCollapses;           /* where it goes */
    CGFloat hiddenPart;            /* how much of it and its divider is outside, 0 to 1 */
    CGFloat slideOffset;           /* the same in points, from the last layout */
    CGFloat otherSize;             /* for the layout: another size to be kept for a moment */
    void (^slideHandler)(void);    /* ends the slide */
}
@end

@implementation _CRSplitPane
@end

/* As AppKit (measured on macOS): a hidden view counts as collapsed, the other panes take its room, and it has its size
   again when it is shown. The view of a controller's item keeps its room: there the item is what collapses. */
static BOOL _cr_pane_collapsed(_CRSplitPane *p) {
    return p->collapsed || (!p->isItem && p->view.isHidden);
}

@implementation NSSplitView {
    BOOL _vertical;
    NSMutableArray<_CRSplitPane *> *_panes;
    /* Of the first, the second ... pane; the lowest priority gives up or takes space first. As AppKit (measured on
       macOS) they belong to the places and not to the views: they stay when panes come, go or move, also those of
       places which have no pane at the moment. A place without one has the default. */
    NSMutableArray<NSNumber *> *_holdingPriorities;
    NSMutableArray<NSNumber *> *_dividerStarts; /* start of each visible divider along the axis, from the last layout */
    NSArray<NSNumber *> *_laidOutDividers;      /* the size of the view and its dividers when a layout last had it painted */
    NSInteger _dragDivider;                     /* the index of the pane before it, -1 when none is being dragged */
    CGFloat _dragGrabOffset;
    _CRSplitPane *_dragCollapsedPane;           /* the pane that this drag collapsed: dragging back expands it */
    CGFloat _dragCollapsedStart;
    CGFloat _dragStartSize;                     /* the size of the pane before the divider when the drag began */
    BOOL _restoredAutosave;
    NSInteger _pendingDividerIndex;             /* reported to the delegate with the next resize notification */
    NSArray<NSNumber *> *_lastSizes;            /* pane sizes at the last notification */
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _vertical = NO; /* AppKit's default: the divider is a horizontal line, panes are stacked */
        _panes = [NSMutableArray array];
        _holdingPriorities = [NSMutableArray array];
        _dividerStarts = [NSMutableArray array];
        _dragDivider = -1;
        _pendingDividerIndex = -1;
        _arrangesAllSubviews = YES;
        _dividerStyle = NSSplitViewDividerStyleThick;
        if (_peer) {
            _crb_view_set_expands(_peer);
            _crb_split_view_grab_dividers(_peer, (__bridge void *)self);
        }
    }
    return self;
}

/* As in AppKit: the panes go from the top */
- (BOOL)isFlipped { return YES; }

- (BOOL)isVertical { return _vertical; }
- (void)setVertical:(BOOL)vertical {
    _vertical = vertical;
    [self _relayout];
}

- (CGFloat)dividerThickness {
    switch (_dividerStyle) {
        case NSSplitViewDividerStyleThin: return 1.0;
        case NSSplitViewDividerStylePaneSplitter: return 10.0;
        default: return 9.0;
    }
}

- (void)setDividerStyle:(NSInteger)dividerStyle {
    _dividerStyle = dividerStyle;
    [self _relayout];
}

- (void)setAutosaveName:(NSString *)autosaveName {
    _autosaveName = [autosaveName copy];
    _restoredAutosave = NO;
    /* (else with the first layout. The least size of the window does without a collapsed pane.) */
    if ([self _savedSizes]) [self _restoreAutosave];
    [self _relayout];
}

#pragma mark Panes

- (_CRSplitPane *)_paneForView:(NSView *)view {
    for (_CRSplitPane *p in _panes) {
        if (p->view == view) return p;
    }
    return nil;
}

- (void)_addPaneForView:(NSView *)view atIndex:(NSUInteger)index {
    if (!view || [self _paneForView:view]) return;
    _CRSplitPane *p = [[_CRSplitPane alloc] init];
    p->view = view;
    /* A pane that has a frame size starts with it; the rest share what is left */
    NSRect f = view.frame;
    CGFloat along = _vertical ? f.size.width : f.size.height;
    p->size = along > 1.0 ? along : -1.0;
    p->laidOutSize = -1.0;
    [_panes insertObject:p atIndex:index];
    [self _relayout];
}

- (NSArray<NSView *> *)arrangedSubviews {
    NSMutableArray<NSView *> *arr = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        if (p->view) [arr addObject:p->view];
    }
    return arr;
}

- (void)addSubview:(NSView *)view {
    [super addSubview:view];
    if (_arrangesAllSubviews) {
        [self _addPaneForView:view atIndex:_panes.count];
    }
}

- (void)addArrangedSubview:(NSView *)view {
    [self insertArrangedSubview:view atIndex:(NSInteger)_panes.count];
}

/* As AppKit (measured on macOS): a view which is arranged already moves; the index counts without it, and one past the
   end is the end. The order of the subviews follows only while all of them are arranged. */
- (void)insertArrangedSubview:(NSView *)view atIndex:(NSInteger)index {
    if (!view) return;
    NSUInteger to = (NSUInteger)index;
    if (index < 0 || to > _panes.count) {
        /* (Apple's raises NSRangeException) */
        fprintf(stderr, "[AppKit] insertArrangedSubview:atIndex: index %ld is beyond the %lu panes of the split view\n",
                (long)index, (unsigned long)_panes.count);
        abort();
    }
    if (view.superview != self) {
        [super addSubview:view]; /* a subview, but arranged only below */
    }
    _CRSplitPane *pane = [self _paneForView:view];
    if (pane) {
        NSMutableArray<_CRSplitPane *> *ordered = [_panes mutableCopy];
        [ordered removeObject:pane];
        [ordered insertObject:pane atIndex:to < ordered.count ? to : ordered.count];
        [self _orderPanes:ordered];
    } else {
        [self _addPaneForView:view atIndex:to];
        pane = [self _paneForView:view];
    }
    if (!_arrangesAllSubviews) return;
    NSUInteger at = [_panes indexOfObject:pane];
    if (at + 1 < _panes.count) [self addSubview:view positioned:NSWindowBelow relativeTo:_panes[at + 1]->view];
    else [self addSubview:view positioned:NSWindowAbove relativeTo:nil];
}

/* The same panes in another order. A pane which moves takes its size with it, so the dividers go where the sizes in the
   new order put them; the holding priorities stay with the places (setHoldingPriority:forSubviewAtIndex:). */
- (void)_orderPanes:(NSMutableArray<_CRSplitPane *> *)ordered {
    if (ordered.count != _panes.count || [ordered isEqualToArray:_panes]) return;
    _panes = ordered;
    [self _relayout];
}

/* As AppKit (measured on macOS): while all subviews are arranged, their order is that of the panes */
- (void)_restackSubview:(NSView *)view atIndex:(NSUInteger)index {
    [super _restackSubview:view atIndex:index];
    if (!_arrangesAllSubviews || ![self _paneForView:view]) return;
    NSMutableArray<_CRSplitPane *> *ordered = [NSMutableArray array];
    for (NSView *sub in self.subviews) {
        _CRSplitPane *p = [self _paneForView:sub];
        if (p) [ordered addObject:p];
    }
    [self _orderPanes:ordered];
}

/* As AppKit: a subview which leaves the split view is no longer arranged (at once, so that it can come back in another
   place) */
- (void)willRemoveSubview:(NSView *)subview {
    [super willRemoveSubview:subview];
    [self _removePaneForView:subview];
}

- (void)_removePaneForView:(NSView *)view {
    _CRSplitPane *p = [self _paneForView:view];
    if (p) {
        [_panes removeObject:p];
        /* a pane which did not show here is a view like any other now: only the program's own hiding stays */
        CRViewPeer peer = [view _peer];
        if (peer) {
            _crb_split_view_show_pane(peer, YES);
            if (view.isHidden) _crb_view_set_visible(peer, NO);
        }
        [self _relayout];
    }
}

/* As AppKit (measured on macOS 27): while all subviews are arranged, one which no longer is one leaves the split view;
   else it stays as a subview */
- (void)removeArrangedSubview:(NSView *)view {
    if (_arrangesAllSubviews && [self _paneForView:view] && view.superview == self) [view removeFromSuperview];
    else [self _removePaneForView:view];
}

- (void)adjustSubviews {
    [self _relayout];
}

- (void)setHoldingPriority:(NSLayoutPriority)priority forSubviewAtIndex:(NSInteger)subviewIndex {
    if (subviewIndex < 0 || (NSUInteger)subviewIndex >= _panes.count) return;
    while (_holdingPriorities.count <= (NSUInteger)subviewIndex) [_holdingPriorities addObject:@(NSLayoutPriorityDefaultLow)];
    _holdingPriorities[(NSUInteger)subviewIndex] = @(priority);
}

- (NSLayoutPriority)holdingPriorityForSubviewAtIndex:(NSInteger)subviewIndex {
    if (subviewIndex < 0 || (NSUInteger)subviewIndex >= _panes.count) return NSLayoutPriorityDefaultLow;
    if ((NSUInteger)subviewIndex >= _holdingPriorities.count) return NSLayoutPriorityDefaultLow;
    return _holdingPriorities[(NSUInteger)subviewIndex].floatValue;
}

- (BOOL)isSubviewCollapsed:(NSView *)subview {
    _CRSplitPane *p = [self _paneForView:subview];
    return p ? _cr_pane_collapsed(p) : NO;
}

- (void)_subviewHiddenDidChange:(NSView *)view {
    if ([self _paneForView:view]) [self _relayout];
}

- (void)_configureSubview:(NSView *)view
          holdingPriority:(float)holding
             minThickness:(CGFloat)minThickness
             maxThickness:(CGFloat)maxThickness
                collapsed:(BOOL)collapsed {
    _CRSplitPane *p = [self _paneForView:view];
    if (!p) return;
    p->isItem = YES;
    [self setHoldingPriority:holding forSubviewAtIndex:(NSInteger)[_panes indexOfObject:p]];
    p->minSize = minThickness > 0.0 ? minThickness : 0.0;
    p->maxSize = maxThickness > 0.0 ? maxThickness : 0.0;
    BOOL changes = p->collapsed != collapsed;
    _CRAppearanceChange *change = [self _willSetPane:p collapsed:collapsed];
    p->collapsed = collapsed;
    [self _relayout];
    if (changes) [self _saveAutosave];
    _CRViewShownDidChangeLater(change);
}

/* The controllers in a pane which collapses disappear, and appear when it expands */
- (_CRAppearanceChange *)_willSetPane:(_CRSplitPane *)p collapsed:(BOOL)collapsed {
    if (p->collapsed == collapsed) return nil;
    return _CRViewShownWillChange(p->view, !collapsed && !p->view.isHidden && _CRViewIsShown(self));
}

- (void)_setSubview:(NSView *)view collapseHandler:(void (^)(void))handler {
    _CRSplitPane *p = [self _paneForView:view];
    if (p) p->collapseHandler = [handler copy];
}

- (void)_setSubview:(NSView *)view expandHandler:(void (^)(void))handler {
    _CRSplitPane *p = [self _paneForView:view];
    if (p) p->expandHandler = [handler copy];
}

- (void)_setSubview:(NSView *)view collapsed:(BOOL)collapsed {
    _CRSplitPane *p = [self _paneForView:view];
    if (!p || p->collapsed == collapsed) return;
    _CRAppearanceChange *change = [self _willSetPane:p collapsed:collapsed];
    p->collapsed = collapsed;
    [self _relayout];
    [self _saveAutosave];
    _CRViewShownDidChangeLater(change);
}

#pragma mark A pane slides

- (BOOL)_canSlideSubview:(NSView *)view {
    _CRSplitPane *p = [self _paneForView:view];
    if (!p || view.isHidden || _dragDivider >= 0 || !_peer || !self.window.visible || !_CRViewIsShown(self)) return NO;
    int W = 0, H = 0;
    _crb_view_size(_peer, &W, &H);
    if (W <= 1 || H <= 1) return NO; /* not laid out yet */
    BOOL before = NO, after = NO, passed = NO;
    for (_CRSplitPane *other in _panes) {
        if (other == p) passed = YES;
        else if (_cr_pane_collapsed(other)) continue;
        else if (passed) after = YES;
        else before = YES;
    }
    return !before || !after;
}

- (CGFloat)_hiddenPartOfSubview:(NSView *)view {
    _CRSplitPane *p = [self _paneForView:view];
    if (!p) return 0.0;
    return p->slides ? p->hiddenPart : p->collapsed ? 1.0 : 0.0;
}

- (void)_slideSubview:(NSView *)view hiddenPart:(CGFloat)part collapses:(BOOL)collapses {
    _CRSplitPane *p = [self _paneForView:view];
    if (!p) return;
    BOOL turns = !p->slides || p->slideCollapses != collapses;
    _CRAppearanceChange *change = [self _willSetPane:p collapsed:NO];
    if (!p->slides) p->slideOffset = -1.0;
    p->collapsed = NO;
    p->slides = YES;
    p->slideCollapses = collapses;
    p->hiddenPart = part;
    _crb_view_set_clips(_peer);
    if (turns) [self _saveAutosave];
    /* (the layout has painted what it moves) */
    CRViewPeer pane = [view _peer];
    if (p->slideOffset < 0.0) _crb_view_queue_place(_peer);
    else if ([self _slideOffsetOfPane:p size:p->size] != p->slideOffset) _crb_split_view_slide_pane(_peer, pane);
    _CRViewShownDidChangeLater(change);
}

- (void)_endSlideOfSubview:(NSView *)view {
    _CRSplitPane *p = [self _paneForView:view];
    if (!p) return;
    p->slides = NO;
    p->hiddenPart = 0.0;
}

- (void)_setSubview:(NSView *)view slideHandler:(void (^)(void))handler {
    _CRSplitPane *p = [self _paneForView:view];
    if (p) p->slideHandler = [handler copy];
}

- (BOOL)_hasSlidingPane {
    for (_CRSplitPane *p in _panes) {
        if (p->slides) return YES;
    }
    return NO;
}

/* The panes are where they go to, and laid out there */
- (void)_endSlides {
    if (![self _hasSlidingPane]) return;
    for (_CRSplitPane *p in [_panes copy]) {
        void (^end)(void) = p->slideHandler;
        if (p->slides && end) end();
    }
    [self _relayoutNow];
}

/* Whole points: what is in the pane has the same places in it with each step */
- (CGFloat)_slideOffsetOfPane:(_CRSplitPane *)p size:(CGFloat)size {
    return floor((size + ([self _visiblePanes].count > 1 ? self.dividerThickness : 0.0)) * p->hiddenPart + 0.5);
}

#pragma mark Autosave

- (NSString *)_autosaveKey {
    return _autosaveName.length > 0 ? [@"NSSplitView Subview Frames " stringByAppendingString:_autosaveName] : nil;
}

/* What is saved is the size of each pane: a number, or for a collapsed item a string, the number and this. (The number is
   what versions read from the string which did not save the collapsed ones.) */
#define CR_COLLAPSED_SUFFIX @" collapsed"

/* The saved sizes, if they are those of the panes there are now */
- (NSArray *)_savedSizes {
    NSString *key = [self _autosaveKey];
    NSArray *saved = key ? [[NSUserDefaults standardUserDefaults] arrayForKey:key] : nil;
    return saved.count == _panes.count ? saved : nil;
}

- (void)_restoreAutosave {
    NSArray *saved = [self _savedSizes];
    NSArray<_CRSplitPane *> *panes = [_panes copy];
    for (NSUInteger i = 0; i < saved.count; i++) {
        double s = [saved[i] doubleValue];
        if (s >= 0.0) panes[i]->size = (CGFloat)s;
    }
    /* (as AppKit: an item which cannot collapse stays) */
    for (NSUInteger i = 0; i < saved.count; i++) {
        void (^collapse)(void) = panes[i]->collapseHandler;
        if (collapse && [saved[i] isKindOfClass:[NSString class]] && [saved[i] hasSuffix:CR_COLLAPSED_SUFFIX]) collapse();
    }
    _restoredAutosave = YES;
}

/* The state in which the panes will be: not one on the way of a slide */
- (void)_saveAutosave {
    NSString *key = [self _autosaveKey];
    if (!key || !_restoredAutosave) return;
    BOOL slides = [self _hasSlidingPane];
    NSMutableArray *sizes = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        CGFloat size = slides && p->size == p->laidOutSize ? p->chosenSize : p->size;
        NSNumber *number = @(size < 0.0 ? -1.0 : (double)size); /* (not known yet: nor when it is read) */
        BOOL collapsed = p->isItem && (p->slides ? p->slideCollapses : p->collapsed);
        [sizes addObject:collapsed ? [number.stringValue stringByAppendingString:CR_COLLAPSED_SUFFIX] : number];
    }
    [[NSUserDefaults standardUserDefaults] setObject:sizes forKey:key];
}

#pragma mark Layout

- (void)_relayout {
    if (!_peer) return;
    _crb_view_queue_place(_peer);
    _crb_view_invalidate(_peer);
}

/* Applies the layout right away if the view has been allocated, so frames are current on return */
- (void)_relayoutNow {
    if (!_peer) return;
    int W = 0, H = 0;
    _crb_view_size(_peer, &W, &H);
    if (W > 1 && H > 1) {
        [self _layoutSubviewsWidth:W height:H];
        _crb_split_view_layout_panes(_peer);
    }
    [self _relayout];
}

- (CGFloat)_effectiveMinOfPane:(_CRSplitPane *)p {
    CGFloat m = p->minSize;
    CRViewPeer w = p->view ? [p->view _peer] : NULL;
    if (w) {
        int mn = 0, natural = 0;
        _crb_view_measure(w, !_vertical, -1, &mn, &natural);
        if ((CGFloat)mn > m) m = (CGFloat)mn;
    }
    return m;
}

/* As in AppKit a split view, and so the window, is no smaller than what is in the panes allows (macOS 27: a window whose
   sidebar needs 285 points stops at 285) */
- (void)_measureOwnLayoutVertical:(BOOL)vertical minimum:(int *)minimum natural:(int *)natural {
    BOOL along = vertical != _vertical;
    CGFloat least = 0.0;
    BOOL first = YES;
    for (_CRSplitPane *p in _panes) {
        if (!p->view || _cr_pane_collapsed(p)) continue;
        if (along) {
            least += [self _effectiveMinOfPane:p] + (first ? 0.0 : self.dividerThickness);
        } else {
            int across = 0;
            if ([p->view _peer]) _crb_view_measure([p->view _peer], vertical, -1, &across, NULL);
            if ((CGFloat)across > least) least = (CGFloat)across;
        }
        first = NO;
    }
    *minimum = *natural = (int)ceil(least);
}

/* Hands out delta (positive: grow, negative: shrink) to the panes of the range, lowest holding priority first;
   panes with the same priority share it in proportion to their size. */
- (void)_distribute:(CGFloat)delta amongPanes:(NSRange)range {
    NSMutableArray<_CRSplitPane *> *cands = [NSMutableArray array];
    NSMutableArray<NSNumber *> *priorities = [NSMutableArray array]; /* theirs */
    for (NSUInteger k = range.location; k < NSMaxRange(range); k++) {
        if (!_cr_pane_collapsed(_panes[k])) {
            float priority = [self holdingPriorityForSubviewAtIndex:(NSInteger)k];
            NSUInteger at = cands.count;
            while (at > 0 && priorities[at - 1].floatValue > priority) at--;
            [cands insertObject:_panes[k] atIndex:at]; /* insertion sort: stable, ascending priority */
            [priorities insertObject:@(priority) atIndex:at];
        }
    }
    NSUInteger i = 0;
    while (i < cands.count && fabs((double)delta) > 0.5) {
        float prio = priorities[i].floatValue;
        NSUInteger j = i;
        CGFloat groupSum = 0.0;
        while (j < cands.count && priorities[j].floatValue == prio) {
            groupSum += cands[j]->size;
            j++;
        }
        CGFloat used = 0.0;
        BOOL stopped = NO; /* a pane is at its limit: the others of the group take its share */
        for (NSUInteger k = i; k < j; k++) {
            _CRSplitPane *p = cands[k];
            CGFloat share = groupSum > 0.0 ? p->size / groupSum : 1.0 / (CGFloat)(j - i);
            CGFloat want = p->size + delta * share;
            CGFloat lo = [self _effectiveMinOfPane:p];
            CGFloat hi = p->maxSize > 0.0 ? p->maxSize : 1e9;
            if (hi < lo) hi = lo;
            if (want < lo || want > hi) stopped = YES;
            if (want < lo) want = lo;
            if (want > hi) want = hi;
            used += want - p->size;
            p->size = want;
        }
        delta -= used;
        if (!stopped || fabs((double)used) < 0.1) i = j;
    }
}

/* As AppKit (measured on macOS): what a resize did to the panes is not kept. A pane which a small window squeezed has its
   size again when there is room, and panes which share the room have their proportion, also after a size of nothing. */
- (void)_startFromChosenSizes {
    BOOL given = NO;
    for (_CRSplitPane *p in _panes) {
        if (p->size != p->laidOutSize) given = YES;
    }
    for (_CRSplitPane *p in _panes) {
        if (given) p->chosenSize = p->size;
        else p->size = p->chosenSize;
    }
}

/* A pane is no smaller than its content needs, whatever its size was before (a saved one, or content which came later),
   as long as there is room for what all panes need */
- (void)_raiseToMinimumsWithin:(CGFloat)available {
    CGFloat needed = 0.0;
    for (_CRSplitPane *p in _panes) {
        if (!_cr_pane_collapsed(p)) needed += [self _effectiveMinOfPane:p];
    }
    if (needed > available) return;
    for (_CRSplitPane *p in _panes) {
        if (_cr_pane_collapsed(p)) continue;
        CGFloat least = [self _effectiveMinOfPane:p];
        if (p->size < least) p->size = least;
    }
}

/* What the panes which show have for themselves, without the dividers */
- (CGFloat)_roomForPanesWithin:(CGFloat)total {
    NSUInteger visible = [self _visiblePanes].count;
    CGFloat available = total - (visible > 1 ? (CGFloat)(visible - 1) * self.dividerThickness : 0.0);
    return available > 0.0 ? available : 0.0;
}

/* The panes which show fill the split view, from the sizes they have */
- (void)_fitPanesWithin:(CGFloat)total {
    CGFloat available = [self _roomForPanesWithin:total];
    [self _raiseToMinimumsWithin:available];
    CGFloat sum = 0.0;
    for (_CRSplitPane *p in _panes) {
        if (!_cr_pane_collapsed(p)) sum += p->size;
    }
    if (fabs((double)(available - sum)) > 0.5) {
        [self _distribute:available - sum amongPanes:NSMakeRange(0, _panes.count)];
    }
}

/* The same while panes slide: those have the sizes they have when they show, and the others are between what they have then
   and what they have when those are gone. So none is ever smaller than in one of the two. */
- (void)_fitSlidingPanesWithin:(CGFloat)total {
    for (_CRSplitPane *p in _panes) p->otherSize = p->size;
    [self _fitPanesWithin:total];
    NSMutableArray<_CRSplitPane *> *sliding = [NSMutableArray array];
    CGFloat offsets = 0.0, whole = 0.0;
    for (_CRSplitPane *p in _panes) {
        if (p->slides) {
            CGFloat part = p->hiddenPart;
            p->slideOffset = [self _slideOffsetOfPane:p size:p->size];
            p->hiddenPart = 1.0;
            whole += [self _slideOffsetOfPane:p size:p->size];
            p->hiddenPart = part;
            offsets += p->slideOffset;
            [sliding addObject:p];
        }
        CGFloat start = p->otherSize;
        p->otherSize = p->size;
        p->size = start;
    }
    for (_CRSplitPane *p in sliding) p->collapsed = YES;
    [self _fitPanesWithin:total];
    for (_CRSplitPane *p in sliding) p->collapsed = NO;
    CGFloat part = whole > 0.0 ? offsets / whole : 0.0;
    for (_CRSplitPane *p in _panes) {
        p->size = p->slides ? p->otherSize : p->otherSize + (p->size - p->otherSize) * part;
    }
}

- (void)_notifyDidResizeWithDividerIndex:(NSInteger)index {
    id del = _delegate;
    if (![del respondsToSelector:@selector(splitViewDidResizeSubviews:)]) return;
    NSDictionary *info = index >= 0 ? @{ @"NSSplitViewDividerIndex": @(index) } : nil;
    NSNotification *n = [NSNotification notificationWithName:@"NSSplitViewDidResizeSubviewsNotification"
                                                      object:self
                                                    userInfo:info];
    [del splitViewDidResizeSubviews:n];
}

- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    for (NSInteger i = (NSInteger)_panes.count - 1; i >= 0; i--) {
        NSView *v = _panes[(NSUInteger)i]->view;
        if (!v || v.superview != self) [_panes removeObjectAtIndex:(NSUInteger)i];
    }
    [_dividerStarts removeAllObjects];
    NSUInteger n = _panes.count;
    if (n == 0 || !_peer) return;
    if (!_restoredAutosave) [self _restoreAutosave];

    CGFloat total = _vertical ? (CGFloat)W : (CGFloat)H;
    CGFloat cross = _vertical ? (CGFloat)H : (CGFloat)W;
    CGFloat t = self.dividerThickness;

    NSUInteger visible = [self _visiblePanes].count;
    CGFloat available = [self _roomForPanesWithin:total];

    /* Panes without a size yet share what the others leave */
    CGFloat decided = 0.0;
    NSUInteger undecided = 0;
    for (_CRSplitPane *p in _panes) {
        if (_cr_pane_collapsed(p)) continue;
        if (p->size < 0.0) undecided++; else decided += p->size;
    }
    if (undecided > 0) {
        CGFloat share = (available - decided) > 0.0 ? (available - decided) / (CGFloat)undecided : 0.0;
        for (_CRSplitPane *p in _panes) {
            if (!_cr_pane_collapsed(p) && p->size < 0.0) p->size = share;
        }
    }

    [self _startFromChosenSizes];
    if ([self _hasSlidingPane]) [self _fitSlidingPanesWithin:total];
    else [self _fitPanesWithin:total];
    for (_CRSplitPane *p in _panes) p->laidOutSize = p->size;

    CGFloat pos = 0.0;
    BOOL first = YES;
    NSUInteger shown = 0;
    for (_CRSplitPane *p in _panes) {
        CRViewPeer w = [p->view _peer];
        if (_cr_pane_collapsed(p)) {
            if (w) _crb_split_view_show_pane(w, NO);
            continue;
        }
        if (w) {
            _crb_split_view_show_pane(w, !p->view.isHidden);
            _crb_view_set_clips(w); /* a narrow pane clips its content */
        }
        shown++;
        if (!first) {
            [_dividerStarts addObject:@((double)pos)];
            pos += t;
        }
        /* The first one slides over the left edge, the last one over the right edge. (One which has come between two others
           on the way goes behind the next one.) */
        CGFloat offset = p->slides ? p->slideOffset : 0.0;
        if (first) pos -= offset;
        CGFloat end = pos + p->size;
        int a = (int)floor(pos + 0.5);
        /* The last pane ends exactly at the edge, so rounding never leaves a gap */
        int b = (int)floor((shown == visible ? total + (first ? -offset : offset) : end) + 0.5);
        if (!first && shown < visible) end -= offset;
        first = NO;
        if (_vertical) {
            [p->view _allocateInParentX:a y:0 width:b - a height:(int)(cross + 0.5)];
        } else {
            [p->view _allocateInParentX:0 y:a width:(int)(cross + 0.5) height:b - a];
        }
        pos = end;
    }

    /* The dividers are all that the split view draws. A layout which leaves them where they are paints nothing: GTK 3
       lays out the window with every step of a scroll. (A pane which changes is painted by itself.) */
    NSMutableArray<NSNumber *> *dividers = [@[ @(W), @(H), @((double)t) ] mutableCopy];
    [dividers addObjectsFromArray:_dividerStarts];
    if (![dividers isEqualToArray:_laidOutDividers]) {
        _laidOutDividers = dividers;
        _crb_view_invalidate(_peer);
    }

    /* Tell the delegate when the pane sizes changed, as AppKit does after resizing subviews */
    NSMutableArray<NSNumber *> *sizes = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        [sizes addObject:@((int)(p->size + 0.5))];
    }
    BOOL changed = _lastSizes.count != sizes.count;
    for (NSUInteger i = 0; !changed && i < sizes.count; i++) {
        changed = _lastSizes[i].intValue != sizes[i].intValue;
    }
    if (changed) {
        _lastSizes = [sizes copy];
        [self _notifyDidResizeWithDividerIndex:_pendingDividerIndex];
    }
}

#pragma mark Dividers

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (_dividerStarts.count == 0 || !_peer) return;
    int width = 0, height = 0;
    _crb_view_size(_peer, &width, &height);
    CGFloat H = (CGFloat)height, W = (CGFloat)width;
    CGFloat t = self.dividerThickness;
    [[NSColor separatorColor] setFill];
    for (NSNumber *s in _dividerStarts) {
        CGFloat start = (CGFloat)s.doubleValue;
        NSRect r = _vertical ? NSMakeRect(start, 0.0, t, H) : NSMakeRect(0.0, start, W, t);
        NSRectFill(r);
    }
}

/* point: view coordinates (flipped) */
- (CGFloat)_alongAxisForPoint:(NSPoint)p {
    return _vertical ? p.x : p.y;
}

/* Where a divider can be grabbed, as in AppKit: the divider as it is drawn, and for a thin one two points more on either
   side (probed on macOS: a thin divider drawn at {289, 0, 1, 300} has the effective rect {287, 0, 5, 300}; the thick
   and the pane splitter styles have none more). The delegate may change it. */
- (NSRect)_effectiveRectOfDividerAtIndex:(NSUInteger)i {
    CGFloat s = (CGFloat)_dividerStarts[i].doubleValue;
    CGFloat t = self.dividerThickness;
    NSRect bounds = self.bounds;
    NSRect drawn = _vertical ? NSMakeRect(s, 0.0, t, bounds.size.height) : NSMakeRect(0.0, s, bounds.size.width, t);
    NSRect effective = drawn;
    if (_dividerStyle == NSSplitViewDividerStyleThin) {
        effective = _vertical ? NSInsetRect(drawn, -2.0, 0.0) : NSInsetRect(drawn, 0.0, -2.0);
    }
    id del = _delegate;
    if ([del respondsToSelector:@selector(splitView:effectiveRect:forDrawnRect:ofDividerAtIndex:)]) {
        effective = [del splitView:self effectiveRect:effective forDrawnRect:drawn
                   ofDividerAtIndex:[self _indexOfVisibleDivider:i]];
    }
    return effective;
}

/* The index which the program knows the i-th visible divider by: that of the pane before it, hidden panes count */
- (NSInteger)_indexOfVisibleDivider:(NSUInteger)i {
    NSArray<_CRSplitPane *> *vis = [self _visiblePanes];
    return i < vis.count ? (NSInteger)[_panes indexOfObject:vis[i]] : -1;
}

- (NSInteger)_dividerAtPoint:(NSPoint)p {
    for (NSUInteger i = 0; i < _dividerStarts.count; i++) {
        NSRect r = [self _effectiveRectOfDividerAtIndex:i];
        /* (only along the axis: the point is on the view, or the view is clipped) */
        CGFloat along = [self _alongAxisForPoint:p];
        CGFloat lo = _vertical ? NSMinX(r) : NSMinY(r);
        CGFloat hi = _vertical ? NSMaxX(r) : NSMaxY(r);
        if (along >= lo && along < hi) return (NSInteger)i;
    }
    return -1;
}

- (NSArray<_CRSplitPane *> *)_visiblePanes {
    NSMutableArray<_CRSplitPane *> *vis = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        if (!_cr_pane_collapsed(p)) [vis addObject:p];
    }
    return vis;
}

/* The divider after the pane of that index, hidden panes count. As AppKit (measured on macOS 27), beside a hidden pane:
   the pane before the divider, or the last pane after it, is shown when the position gives it at least half the size it
   had; if not, nothing moves. A hidden pane after the divider which is not the last one stays hidden: the divider is
   then that of the next pane which shows. */
- (void)setPosition:(CGFloat)position ofDividerAtIndex:(NSInteger)dividerIndex {
    [self _endSlides];
    if (dividerIndex < 0 || (NSUInteger)dividerIndex + 1 >= _panes.count) return;
    NSUInteger i = (NSUInteger)dividerIndex;
    for (_CRSplitPane *p in _panes) {
        if (!_cr_pane_collapsed(p)) continue;
        [self _relayoutNow]; /* (it may have been hidden just now: the others have its room first) */
        break;
    }
    if (i + 1 >= _panes.count) return;
    BOOL lastIsNext = i + 2 == _panes.count;
    if (_cr_pane_collapsed(_panes[i]) || (lastIsNext && _cr_pane_collapsed(_panes[i + 1]))) {
        [self _showPaneBesideDivider:i atPosition:position];
    } else {
        [self _moveDivider:dividerIndex toPosition:position userDrag:NO];
    }
}

/* As AppKit (measured on macOS 27): between the start of the pane before the divider and the end of the pane after it, less
   the divider. It is only what the frames say: a hidden pane counts with the frame it had, and neither the delegate nor the
   least sizes of the panes matter. -1 for a divider which there is not. (Under a controller AppKit gives other numbers,
   which depend on the limits of the first and the last item.) */
- (CGFloat)minPossiblePositionOfDividerAtIndex:(NSInteger)dividerIndex {
    if (dividerIndex < 0 || (NSUInteger)dividerIndex + 1 >= _panes.count) return -1.0;
    NSRect before = _panes[(NSUInteger)dividerIndex]->view.frame;
    return _vertical ? NSMinX(before) : NSMinY(before);
}

- (CGFloat)maxPossiblePositionOfDividerAtIndex:(NSInteger)dividerIndex {
    if (dividerIndex < 0 || (NSUInteger)dividerIndex + 1 >= _panes.count) return -1.0;
    NSRect after = _panes[(NSUInteger)dividerIndex + 1]->view.frame;
    return (_vertical ? NSMaxX(after) : NSMaxY(after)) - self.dividerThickness;
}

/* Where the delegate allows a divider to be, of what lo and hi allow */
- (CGFloat)_constrainPosition:(CGFloat)pos ofDivider:(NSInteger)d from:(CGFloat)lo to:(CGFloat)hi {
    id del = _delegate;
    if ([del respondsToSelector:@selector(splitView:constrainMinCoordinate:ofSubviewAt:)]) {
        lo = [del splitView:self constrainMinCoordinate:lo ofSubviewAt:d];
    }
    if ([del respondsToSelector:@selector(splitView:constrainMaxCoordinate:ofSubviewAt:)]) {
        hi = [del splitView:self constrainMaxCoordinate:hi ofSubviewAt:d];
    }
    if (hi < lo) hi = lo;
    if (pos < lo) pos = lo;
    if (pos > hi) pos = hi;
    if ([del respondsToSelector:@selector(splitView:constrainSplitPosition:ofSubviewAt:)]) {
        pos = [del splitView:self constrainSplitPosition:pos ofSubviewAt:d];
    }
    return pos;
}

/* Shows the hidden pane before the divider, or the last one after it, if it gets enough room there. The other panes
   start from the sizes they had with it, and on each side of the divider the holding priorities say which of them take
   what is missing or left. */
- (void)_showPaneBesideDivider:(NSUInteger)d atPosition:(CGFloat)pos {
    int width = 0, height = 0;
    if (_peer) _crb_view_size(_peer, &width, &height);
    CGFloat total = _vertical ? (CGFloat)width : (CGFloat)height;
    if (total <= 1.0) return; /* not laid out yet */

    CGFloat t = self.dividerThickness;
    CGFloat start = 0.0;       /* of the pane before the divider */
    CGFloat nextEnd = -1.0;    /* the end of the next pane which shows after the divider */
    CGFloat nextLeast = 0.0;
    CGFloat at = 0.0;
    for (NSUInteger k = 0; k < _panes.count; k++) {
        _CRSplitPane *p = _panes[k];
        if (k == d) start = at;
        if (_cr_pane_collapsed(p)) continue;
        if (p->size < 0.0) return; /* not laid out yet */
        if (k > d && nextEnd < 0.0) {
            nextEnd = at + p->size;
            nextLeast = [self _effectiveMinOfPane:p];
        }
        at += p->size + t;
    }

    _CRSplitPane *before = _panes[d], *after = _panes[d + 1];
    BOOL beforeHidden = _cr_pane_collapsed(before);
    BOOL afterIsLast = d + 2 == _panes.count && _cr_pane_collapsed(after);
    CGFloat lo = start + [self _effectiveMinOfPane:before];
    CGFloat hi = nextEnd >= 0.0 ? nextEnd - t - nextLeast : total - t - (afterIsLast ? [self _effectiveMinOfPane:after] : 0.0);
    pos = [self _constrainPosition:pos ofDivider:(NSInteger)d from:lo to:hi];

    _CRSplitPane *shown = nil;
    CGFloat room = 0.0;
    if (beforeHidden) {
        room = pos - start;
        if (room > 0.0 && room >= before->size / 2.0) shown = before;
    }
    if (!shown && afterIsLast) {
        room = total - pos - t;
        if (room > 0.0 && room >= after->size / 2.0) shown = after;
    }
    if (!shown) return;

    if (shown->size < 0.0) shown->size = room;
    if (shown->isItem) {
        void (^expand)(void) = shown->expandHandler;
        if (expand) expand();
    } else {
        shown->view.hidden = NO;
    }
    if (_cr_pane_collapsed(shown)) return; /* (the program hid it again) */

    /* what the layout made of the sizes while the pane was hidden is not what they start from */
    for (_CRSplitPane *p in _panes) {
        if (p->size == p->laidOutSize) p->size = p->chosenSize;
    }
    if (!_cr_pane_collapsed(before)) {
        CGFloat sizes[2] = { 0.0, 0.0 };
        NSUInteger counts[2] = { 0, 0 };
        for (NSUInteger k = 0; k < _panes.count; k++) {
            if (_cr_pane_collapsed(_panes[k])) continue;
            sizes[k > d] += _panes[k]->size;
            counts[k > d]++;
        }
        if (counts[1] > 0) {
            CGFloat first = pos - (CGFloat)(counts[0] - 1) * t, second = total - pos - (CGFloat)counts[1] * t;
            [self _distribute:fmax(first, 0.0) - sizes[0] amongPanes:NSMakeRange(0, d + 1)];
            [self _distribute:fmax(second, 0.0) - sizes[1] amongPanes:NSMakeRange(d + 1, _panes.count - d - 1)];
        }
    }
    for (_CRSplitPane *p in _panes) {
        p->chosenSize = p->size;
        p->laidOutSize = p->size;
    }
    [self _relayoutNow];
}

/* d: the index of the pane before the divider, which shows */
- (void)_moveDivider:(NSInteger)d toPosition:(CGFloat)pos userDrag:(BOOL)drag {
    NSArray<_CRSplitPane *> *vis = [self _visiblePanes];
    if (d < 0 || (NSUInteger)d >= _panes.count) return;
    _CRSplitPane *a = _panes[(NSUInteger)d];
    NSUInteger at = [vis indexOfObject:a];
    if (at == NSNotFound || at + 1 >= vis.count) return;
    _CRSplitPane *b = vis[at + 1];
    if (a->size < 0.0 || b->size < 0.0) return; /* not laid out yet */

    CGFloat t = self.dividerThickness;
    CGFloat start = 0.0;
    for (NSUInteger k = 0; k < at; k++) start += vis[k]->size + t;
    CGFloat combined = a->size + b->size;

    /* Dragged past half of its minimum, a pane that can collapse collapses */
    if (drag && a->collapseHandler && a->minSize > 0.0 && pos < start + a->minSize / 2.0) {
        void (^handler)(void) = a->collapseHandler;
        _dragCollapsedPane = a;
        _dragCollapsedStart = start;
        /* the drag has shrunk the pane on its way to the edge: it comes back with the width it had when the drag began,
           not the narrowest it can be */
        if (_dragStartSize > 0.0) {
            b->size += a->size - _dragStartSize;
            a->size = _dragStartSize;
        }
        handler();
        return;
    }

    CGFloat lo = start + [self _effectiveMinOfPane:a];
    CGFloat hi = start + combined - [self _effectiveMinOfPane:b];
    if (a->maxSize > 0.0 && start + a->maxSize < hi) hi = start + a->maxSize;
    if (b->maxSize > 0.0 && start + combined - b->maxSize > lo) lo = start + combined - b->maxSize;
    pos = [self _constrainPosition:pos ofDivider:d from:lo to:hi];

    CGFloat newA = pos - start;
    if (newA < 0.0) newA = 0.0;
    if (newA > combined) newA = combined;
    a->size = newA;
    b->size = combined - newA;

    /* The divider index is reported to the delegate only for drags by the user */
    _pendingDividerIndex = drag ? d : -1;
    [self _relayoutNow];
    _pendingDividerIndex = -1;
}

/* The grab margin of a divider (a few points either side of it, which are on the panes) belongs to the split view, as a
   divider can be thinner than a finger: a pane which takes clicks (a table, a text view) would otherwise have them. */
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (!hit || hit == self || _dividerStarts.count == 0) return hit;
    NSPoint local = [self convertPoint:point fromView:self.superview];
    return [self _dividerAtPoint:local] >= 0 ? self : hit;
}

- (BOOL)_dividerGrabsPoint:(NSPoint)point {
    return [self _dividerAtPoint:point] >= 0;
}

- (void)mouseDown:(NSEvent *)event {
    /* (a divider which moves under the pointer is gone from there then, or where it goes to) */
    [self _endSlides];
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger d = [self _dividerAtPoint:local];
    if (d < 0) {
        [super mouseDown:event];
        return;
    }
    /* a new press starts afresh: the end of the one before may never have come (the pane under the pointer was hidden by a
       collapse, a toolkit's grab went elsewhere), and what that drag collapsed must not hold on to the next one */
    _dragCollapsedPane = nil;
    _dragDivider = [self _indexOfVisibleDivider:(NSUInteger)d];
    _dragStartSize = _dragDivider >= 0 ? _panes[(NSUInteger)_dragDivider]->size : 0.0;
    _dragGrabOffset = [self _alongAxisForPoint:local] - (CGFloat)_dividerStarts[(NSUInteger)d].doubleValue;
}

- (void)mouseDragged:(NSEvent *)event {
    if (_dragDivider < 0) {
        [super mouseDragged:event];
        return;
    }
    CGFloat along = [self _alongAxisForPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    CGFloat want = along - _dragGrabOffset;
    if (_dragCollapsedPane) {
        /* The drag collapsed a pane and still goes on: past the point where it collapsed, it opens again */
        _CRSplitPane *pane = _dragCollapsedPane;
        if (want > _dragCollapsedStart + pane->minSize / 2.0 && pane->expandHandler) {
            _dragCollapsedPane = nil;
            void (^expand)(void) = pane->expandHandler;
            expand();
            [self _relayoutNow];
            [self _moveDivider:_dragDivider toPosition:want userDrag:YES];
        }
        return;
    }
    [self _moveDivider:_dragDivider toPosition:want userDrag:YES];
}

- (void)mouseUp:(NSEvent *)event {
    if (_dragDivider < 0) {
        [super mouseUp:event];
        return;
    }
    _dragDivider = -1;
    _dragCollapsedPane = nil;
    [self _saveAutosave];
}

- (void)_updateCursorForPoint:(NSPoint)p {
    if (!_peer) return;
    BOOL over = _dragDivider >= 0 || [self _dividerAtPoint:p] >= 0;
    _crb_view_set_cursor(_peer, over ? (_vertical ? "col-resize" : "row-resize") : NULL);
}

/* The dividers are dragged with the view's own mouse events (mouseDown:, mouseDragged:, mouseUp:), which work on every
   backend. Dividers can be thinner than a finger and the panes cover the grab margin around them: an event on a pane
   reaches the split view through the responder chain, a pane which handles the event itself keeps it. */

@end

/* (not from mouseMoved:, which a view gets only for a tracking area) */
void _CRSplitViewsPointerMoved(NSView *view, NSPoint windowPoint) {
    for (NSView *v = view; v; v = v.superview) {
        if (![v isKindOfClass:[NSSplitView class]]) continue;
        [(NSSplitView *)v _updateCursorForPoint:[v convertPoint:windowPoint fromView:nil]];
    }
}

/* A backend finds the view under the pointer from the widgets (the one with a native control, a table's own pane, a
   scroll bar) and not always with -hitTest: from the top, which is where the split view takes the margin of its
   dividers. So the margin is asked for again here, from the view the backend found outwards: the innermost split view
   which has a divider (or the grab margin of one) under the point. */
NSView *_CRSplitViewDividerGrabbing(NSView *view, NSPoint windowPoint) {
    for (NSView *v = view; v; v = v.superview) {
        if (![v isKindOfClass:[NSSplitView class]]) continue;
        NSPoint local = [v convertPoint:windowPoint fromView:nil];
        if ([(NSSplitView *)v _dividerGrabsPoint:local]) return v;
    }
    return nil;
}
