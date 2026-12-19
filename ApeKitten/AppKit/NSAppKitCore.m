/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#import <objc/runtime.h>
#import <math.h>
#import <stdlib.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- NSClipView, NSScrollView (GtkScrolledWindow), NSSplitView (GtkPaned) --- */

@implementation NSClipView
- (NSRect)documentVisibleRect { return self.bounds; }
- (void)scrollToPoint:(NSPoint)newOrigin { (void)newOrigin; }
@end

@implementation NSScrollView {
    NSView *_documentView;
    NSClipView *_clipView;
}

- (CRViewPeer)_createPeer {
    GtkWidget *sw = _cr_gtk_scrolled_new();
    gtk_widget_set_hexpand(sw, TRUE);
    gtk_widget_set_vexpand(sw, TRUE);
    return sw;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _clipView = [[NSClipView alloc] initWithFrame:frameRect];
        [_clipView _setSuperview:self];
        _hasVerticalScroller = YES;
        _hasHorizontalScroller = NO;
        [self _syncPolicies];
    }
    return self;
}

- (NSClipView *)contentView { return _clipView; }
- (void)setContentView:(NSClipView *)contentView {
    _clipView = contentView;
    [_clipView _setSuperview:self];
    if (_clipView && _clipView.documentView) {
        self.documentView = _clipView.documentView;
    }
}
- (NSView *)documentView { return _documentView; }

- (void)setDocumentView:(NSView *)documentView {
    _documentView = documentView;
    _clipView.documentView = documentView;
    if (documentView) {
        [documentView _setSuperview:self];
    }
    if (_peer) {
        _cr_gtk_set_child(_peer, documentView ? [documentView _peer] : NULL);
    }
}

- (NSRect)documentVisibleRect {
    return self.bounds;
}

- (NSSize)contentSize {
    return self.bounds.size;
}

- (void)reflectScrolledClipView:(NSClipView *)cView {
    (void)cView;
}

- (void)_syncPolicies {
    if (!_peer) return;
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(_peer),
                                   _hasHorizontalScroller ? GTK_POLICY_AUTOMATIC : GTK_POLICY_NEVER,
                                   _hasVerticalScroller ? GTK_POLICY_AUTOMATIC : GTK_POLICY_NEVER);
}

- (void)setHasVerticalScroller:(BOOL)flag { _hasVerticalScroller = flag; [self _syncPolicies]; }
- (void)setHasHorizontalScroller:(BOOL)flag { _hasHorizontalScroller = flag; [self _syncPolicies]; }
- (void)setBorderType:(NSUInteger)borderType {
    _borderType = borderType;
    if (_peer) {
        _cr_gtk_scrolled_set_frame(_peer, borderType != 0 ? TRUE : FALSE);
    }
}

- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (hit == self && _documentView) {
        NSPoint local = [self convertPoint:point fromView:self.superview];
        NSView *docHit = [_documentView hitTest:local];
        if (docHit) return docHit;
    }
    return hit;
}

@end

/* --- NSSplitView: N panes along one axis, with draggable dividers, laid out by ApeKitten itself --- */

@interface _CRSplitPane : NSObject {
@public
    __weak NSView *view;
    CGFloat size;            /* along the split axis; negative until decided */
    float holdingPriority;   /* the lowest priority gives up or takes space first */
    CGFloat minSize;         /* 0: none */
    CGFloat maxSize;         /* 0: none */
    BOOL collapsed;
    void (^collapseHandler)(void); /* set when dragging the pane's divider far enough collapses it */
    void (^expandHandler)(void);   /* the reverse, while the same drag goes on */
}
@end

@implementation _CRSplitPane
@end

@implementation NSSplitView {
    BOOL _vertical;
    NSMutableArray<_CRSplitPane *> *_panes;
    NSMutableArray<NSNumber *> *_dividerStarts; /* start of each visible divider along the axis, from the last layout */
    NSInteger _dragDivider;                     /* -1 when no divider is being dragged */
    CGFloat _dragGrabOffset;
    _CRSplitPane *_dragCollapsedPane;           /* the pane that this drag collapsed: dragging back expands it */
    CGFloat _dragCollapsedStart;
    BOOL _restoredAutosave;
    NSInteger _pendingDividerIndex;             /* reported to the delegate with the next resize notification */
    NSArray<NSNumber *> *_lastSizes;            /* pane sizes at the last notification */
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _vertical = NO; /* AppKit's default: the divider is a horizontal line, panes are stacked */
        _panes = [NSMutableArray array];
        _dividerStarts = [NSMutableArray array];
        _dragDivider = -1;
        _pendingDividerIndex = -1;
        _arrangesAllSubviews = YES;
        _dividerStyle = NSSplitViewDividerStyleThick;
        if (_peer) {
            gtk_widget_set_hexpand(_peer, TRUE);
            gtk_widget_set_vexpand(_peer, TRUE);
        }
    }
    return self;
}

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
    p->holdingPriority = 250.0f;
    /* A pane that has a frame size starts with it; the rest share what is left */
    NSRect f = view.frame;
    CGFloat along = _vertical ? f.size.width : f.size.height;
    p->size = along > 1.0 ? along : -1.0;
    if (index > _panes.count) index = _panes.count;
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

- (void)insertArrangedSubview:(NSView *)view atIndex:(NSInteger)index {
    if (!view) return;
    if (view.superview != self) {
        [super addSubview:view]; /* a subview, but arranged only below */
    }
    [self _addPaneForView:view atIndex:index < 0 ? 0 : (NSUInteger)index];
}

- (void)removeArrangedSubview:(NSView *)view {
    _CRSplitPane *p = [self _paneForView:view];
    if (p) {
        [_panes removeObject:p];
        [self _relayout];
    }
}

- (void)adjustSubviews {
    [self _relayout];
}

- (void)setHoldingPriority:(NSLayoutPriority)priority forSubviewAtIndex:(NSInteger)subviewIndex {
    if (subviewIndex >= 0 && (NSUInteger)subviewIndex < _panes.count) {
        _panes[(NSUInteger)subviewIndex]->holdingPriority = priority;
    }
}

- (NSLayoutPriority)holdingPriorityForSubviewAtIndex:(NSInteger)subviewIndex {
    if (subviewIndex < 0 || (NSUInteger)subviewIndex >= _panes.count) return NSLayoutPriorityDefaultLow;
    return _panes[(NSUInteger)subviewIndex]->holdingPriority;
}

- (BOOL)isSubviewCollapsed:(NSView *)subview {
    _CRSplitPane *p = [self _paneForView:subview];
    return p ? p->collapsed : NO;
}

- (void)_configureSubview:(NSView *)view
          holdingPriority:(float)holding
             minThickness:(CGFloat)minThickness
             maxThickness:(CGFloat)maxThickness
                collapsed:(BOOL)collapsed {
    _CRSplitPane *p = [self _paneForView:view];
    if (!p) return;
    p->holdingPriority = holding;
    p->minSize = minThickness > 0.0 ? minThickness : 0.0;
    p->maxSize = maxThickness > 0.0 ? maxThickness : 0.0;
    p->collapsed = collapsed;
    [self _relayout];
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
    p->collapsed = collapsed;
    [self _relayout];
    [self _saveAutosave];
}

#pragma mark Autosave

- (NSString *)_autosaveKey {
    return _autosaveName.length > 0 ? [@"NSSplitView Subview Frames " stringByAppendingString:_autosaveName] : nil;
}

- (void)_restoreAutosave {
    _restoredAutosave = YES;
    NSString *key = [self _autosaveKey];
    if (!key) return;
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
    if (saved.count != _panes.count) return;
    for (NSUInteger i = 0; i < _panes.count; i++) {
        double s = [saved[i] doubleValue];
        if (s >= 0.0) _panes[i]->size = (CGFloat)s;
    }
}

- (void)_saveAutosave {
    NSString *key = [self _autosaveKey];
    if (!key) return;
    NSMutableArray *sizes = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        [sizes addObject:@(p->size < 0.0 ? 0.0 : (double)p->size)];
    }
    [[NSUserDefaults standardUserDefaults] setObject:sizes forKey:key];
}

#pragma mark Layout

- (void)_relayout {
    if (!_peer) return;
    gtk_widget_queue_allocate(_peer);
    gtk_widget_queue_draw(_peer);
}

/* Applies the layout right away if the view has been allocated, so frames are current on return */
- (void)_relayoutNow {
    if (!_peer) return;
    int W = _cr_gtk_width(_peer);
    int H = _cr_gtk_height(_peer);
    if (W > 1 && H > 1) {
        [self _layoutSubviewsWidth:W height:H];
    }
    [self _relayout];
}

- (CGFloat)_effectiveMinOfPane:(_CRSplitPane *)p {
    CGFloat m = p->minSize;
    GtkWidget *w = p->view ? [p->view _peer] : NULL;
    if (w) {
        int mn = 0;
        _cr_gtk_measure(w, _vertical ? GTK_ORIENTATION_HORIZONTAL : GTK_ORIENTATION_VERTICAL, -1, &mn, NULL);
        if ((CGFloat)mn > m) m = (CGFloat)mn;
    }
    return m;
}

/* Hands out delta (positive: grow, negative: shrink) to the panes, lowest holding priority first;
   panes with the same priority share it in proportion to their size. */
- (void)_distribute:(CGFloat)delta {
    NSMutableArray<_CRSplitPane *> *cands = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        if (!p->collapsed) {
            NSUInteger at = cands.count;
            while (at > 0 && cands[at - 1]->holdingPriority > p->holdingPriority) at--;
            [cands insertObject:p atIndex:at]; /* insertion sort: stable, ascending priority */
        }
    }
    NSUInteger i = 0;
    while (i < cands.count && fabs((double)delta) > 0.5) {
        float prio = cands[i]->holdingPriority;
        NSUInteger j = i;
        CGFloat groupSum = 0.0;
        while (j < cands.count && cands[j]->holdingPriority == prio) {
            groupSum += cands[j]->size;
            j++;
        }
        CGFloat used = 0.0;
        for (NSUInteger k = i; k < j; k++) {
            _CRSplitPane *p = cands[k];
            CGFloat share = groupSum > 0.0 ? p->size / groupSum : 1.0 / (CGFloat)(j - i);
            CGFloat want = p->size + delta * share;
            CGFloat lo = [self _effectiveMinOfPane:p];
            CGFloat hi = p->maxSize > 0.0 ? p->maxSize : 1e9;
            if (hi < lo) hi = lo;
            if (want < lo) want = lo;
            if (want > hi) want = hi;
            used += want - p->size;
            p->size = want;
        }
        delta -= used;
        i = j;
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

    NSUInteger visible = 0;
    for (_CRSplitPane *p in _panes) {
        if (!p->collapsed) visible++;
    }
    CGFloat available = total - (visible > 1 ? (CGFloat)(visible - 1) * t : 0.0);
    if (available < 0.0) available = 0.0;

    /* Panes without a size yet share what the others leave */
    CGFloat decided = 0.0;
    NSUInteger undecided = 0;
    for (_CRSplitPane *p in _panes) {
        if (p->collapsed) continue;
        if (p->size < 0.0) undecided++; else decided += p->size;
    }
    if (undecided > 0) {
        CGFloat share = (available - decided) > 0.0 ? (available - decided) / (CGFloat)undecided : 0.0;
        for (_CRSplitPane *p in _panes) {
            if (!p->collapsed && p->size < 0.0) p->size = share;
        }
    }

    CGFloat sum = 0.0;
    for (_CRSplitPane *p in _panes) {
        if (!p->collapsed) sum += p->size;
    }
    if (fabs((double)(available - sum)) > 0.5) {
        [self _distribute:available - sum];
    }

    CGFloat pos = 0.0;
    BOOL first = YES;
    NSUInteger shown = 0;
    for (_CRSplitPane *p in _panes) {
        GtkWidget *w = [p->view _peer];
        if (p->collapsed) {
            if (w) gtk_widget_set_visible(w, FALSE);
            continue;
        }
        if (w) {
            gtk_widget_set_visible(w, p->view.isHidden ? FALSE : TRUE);
            _cr_gtk_set_clip_to_allocation(w); /* a narrow pane clips its content */
        }
        shown++;
        if (!first) {
            [_dividerStarts addObject:@((double)pos)];
            pos += t;
        }
        first = NO;
        CGFloat end = pos + p->size;
        int a = (int)(pos + 0.5);
        /* The last pane ends exactly at the edge, so rounding never leaves a gap */
        int b = (shown == visible) ? (int)(total + 0.5) : (int)(end + 0.5);
        if (_vertical) {
            [p->view _allocateInParentX:a y:0 width:b - a height:(int)(cross + 0.5)];
        } else {
            [p->view _allocateInParentX:0 y:a width:(int)(cross + 0.5) height:b - a];
        }
        pos = end;
    }
    gtk_widget_queue_draw(_peer);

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
    CGFloat H = (CGFloat)_cr_gtk_height(_peer);
    CGFloat W = (CGFloat)_cr_gtk_width(_peer);
    CGFloat t = self.dividerThickness;
    [[NSColor separatorColor] setFill];
    for (NSNumber *s in _dividerStarts) {
        CGFloat start = (CGFloat)s.doubleValue;
        /* drawing coordinates have their origin at the bottom left */
        NSRect r = _vertical ? NSMakeRect(start, 0.0, t, H) : NSMakeRect(0.0, H - start - t, W, t);
        NSRectFill(r);
    }
}

/* point: view coordinates, origin at the bottom left */
- (CGFloat)_alongAxisForPoint:(NSPoint)p {
    return _vertical ? p.x : ((CGFloat)_cr_gtk_height(_peer) - p.y);
}

- (NSInteger)_dividerAtPoint:(NSPoint)p {
    CGFloat along = [self _alongAxisForPoint:p];
    CGFloat t = self.dividerThickness;
    for (NSUInteger i = 0; i < _dividerStarts.count; i++) {
        CGFloat s = (CGFloat)_dividerStarts[i].doubleValue;
        if (along >= s - 3.0 && along <= s + t + 3.0) return (NSInteger)i;
    }
    return -1;
}

- (NSArray<_CRSplitPane *> *)_visiblePanes {
    NSMutableArray<_CRSplitPane *> *vis = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        if (!p->collapsed) [vis addObject:p];
    }
    return vis;
}

- (void)setPosition:(CGFloat)position ofDividerAtIndex:(NSInteger)dividerIndex {
    [self _moveDivider:dividerIndex toPosition:position userDrag:NO];
}

- (void)_moveDivider:(NSInteger)d toPosition:(CGFloat)pos userDrag:(BOOL)drag {
    NSArray<_CRSplitPane *> *vis = [self _visiblePanes];
    if (d < 0 || (NSUInteger)d + 1 >= vis.count) return;
    _CRSplitPane *a = vis[(NSUInteger)d];
    _CRSplitPane *b = vis[(NSUInteger)d + 1];
    if (a->size < 0.0 || b->size < 0.0) return; /* not laid out yet */

    CGFloat t = self.dividerThickness;
    CGFloat start = 0.0;
    for (NSInteger k = 0; k < d; k++) start += vis[(NSUInteger)k]->size + t;
    CGFloat combined = a->size + b->size;

    /* Dragged past half of its minimum, a pane that can collapse collapses */
    if (drag && a->collapseHandler && a->minSize > 0.0 && pos < start + a->minSize / 2.0) {
        void (^handler)(void) = a->collapseHandler;
        _dragCollapsedPane = a;
        _dragCollapsedStart = start;
        handler();
        return;
    }

    CGFloat lo = start + [self _effectiveMinOfPane:a];
    CGFloat hi = start + combined - [self _effectiveMinOfPane:b];
    if (a->maxSize > 0.0 && start + a->maxSize < hi) hi = start + a->maxSize;
    if (b->maxSize > 0.0 && start + combined - b->maxSize > lo) lo = start + combined - b->maxSize;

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

- (void)mouseDown:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger d = [self _dividerAtPoint:local];
    if (d < 0) {
        [super mouseDown:event];
        return;
    }
    _dragDivider = d;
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

- (void)mouseMoved:(NSEvent *)event {
    [super mouseMoved:event];
    [self _updateCursorForPoint:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)_updateCursorForPoint:(NSPoint)p {
    if (!_peer) return;
    BOOL over = _dragDivider >= 0 || [self _dividerAtPoint:p] >= 0;
    _cr_gtk_set_cursor(_peer, over ? (_vertical ? "col-resize" : "row-resize") : NULL);
}

/* The dividers are dragged with the view's own mouse events (mouseDown:, mouseDragged:, mouseUp:, mouseMoved:),
   which work on every backend. Dividers can be thinner than a finger and the panes cover the grab margin around
   them: an event on a pane reaches the split view through the responder chain, a pane which handles the event
   itself keeps it. */

@end

/* --- NSPasteboard (GTK4 GdkClipboard + typed NSKeyedArchiver store) --- */

NSPasteboardType const NSPasteboardTypeString = @"public.utf8-plain-text";
NSPasteboardType const NSPasteboardTypeFileURL = @"public.file-url";
NSPasteboardName const NSPasteboardNameGeneral = @"NSGeneralPboard";
NSPasteboardName const NSPasteboardNameDrag = @"NSDragPboard";

@implementation NSString (NSPasteboardSupport)

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ NSPasteboardTypeString ];
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:NSPasteboardTypeString]) {
        return self;
    }
    return nil;
}

+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ NSPasteboardTypeString ];
}

- (instancetype)initWithPasteboardPropertyList:(id)propertyList ofType:(NSPasteboardType)type {
    (void)type;
    if ([propertyList isKindOfClass:[NSString class]]) {
        return [(NSString *)propertyList copy];
    }
    return nil;
}

@end

/* A URL is written to a pasteboard as a file URL (what the file drops of other programs carry) */
@implementation NSURL (NSPasteboardSupport)

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ NSPasteboardTypeFileURL ];
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:NSPasteboardTypeFileURL]) {
        return [self absoluteString];
    }
    return nil;
}

@end

@implementation NSDraggingItem

- (instancetype)initWithPasteboardWriter:(id<NSPasteboardWriting>)pasteboardWriter {
    self = [super init];
    if (self) {
        _item = pasteboardWriter;
        _draggingFrame = NSZeroRect;
    }
    return self;
}

- (void)setDraggingFrame:(NSRect)frame contents:(id)contents {
    _draggingFrame = frame;
    _draggingContents = contents;
}

@end

@implementation NSDraggingSession {
    NSPasteboard *_draggingPasteboard;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _draggingPasteboard = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
        _draggingSourceOperationMask = NSDragOperationCopy | NSDragOperationMove;
    }
    return self;
}

- (NSPasteboard *)draggingPasteboard {
    return _draggingPasteboard;
}

@end

@implementation NSPasteboard {
    NSString *_name;
    NSMutableDictionary<NSString *, NSData *> *_dataByType;
    NSMutableArray<NSMutableDictionary<NSString *, NSData *> *> *_items;
    NSInteger _changeCount;
}

static NSMutableDictionary<NSString *, NSPasteboard *> *g_pasteboards = nil;

+ (NSPasteboard *)generalPasteboard {
    return [self pasteboardWithName:NSPasteboardNameGeneral];
}

+ (NSPasteboard *)pasteboardWithName:(NSPasteboardName)name {
    if (!name) name = NSPasteboardNameGeneral;
    if (!g_pasteboards) {
        g_pasteboards = [NSMutableDictionary dictionary];
    }
    NSPasteboard *pb = g_pasteboards[name];
    if (!pb) {
        pb = [[NSPasteboard alloc] _initWithName:name];
        g_pasteboards[name] = pb;
    }
    return pb;
}

- (instancetype)_initWithName:(NSString *)name {
    self = [super init];
    if (self) {
        _name = [name copy];
        _dataByType = [NSMutableDictionary dictionary];
        _items = [NSMutableArray array];
    }
    return self;
}

- (NSPasteboardName)name { return _name; }
- (NSArray<NSPasteboardType> *)types { return [_dataByType allKeys]; }
/* One item for each writer, as written (an item holds the data of its types) */
- (NSArray *)pasteboardItems {
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary<NSString *, NSData *> *itemDict in _items) {
        if (itemDict.count == 0) continue;
        NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
        for (NSString *type in itemDict) [item setData:itemDict[type] forType:type];
        [result addObject:item];
    }
    return result;
}

- (NSInteger)clearContents {
    [_dataByType removeAllObjects];
    [_items removeAllObjects];
    _changeCount++;
    return _changeCount;
}

- (NSInteger)declareTypes:(NSArray<NSPasteboardType> *)newTypes owner:(id)newOwner {
    (void)newTypes; (void)newOwner;
    return [self clearContents];
}

- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)dataType {
    if (!string || !dataType) return NO;
    const char *s = [string UTF8String];
    NSData *d = [NSData dataWithBytes:s length:strlen(s)];
    BOOL ok = [self setData:d forType:dataType];
    if (ok && [_name isEqualToString:NSPasteboardNameGeneral] && [dataType isEqualToString:NSPasteboardTypeString]) {
        _cr_gtk_clipboard_set_text(s);
    }
    return ok;
}

- (NSString *)stringForType:(NSPasteboardType)dataType {
    NSData *d = [self dataForType:dataType];
    if (!d || !d.bytes) return nil;
    char *buf = (char *)malloc(d.length + 1);
    if (!buf) return nil;
    memcpy(buf, d.bytes, d.length);
    buf[d.length] = '\0';
    NSString *res = [NSString stringWithUTF8String:buf];
    free(buf);
    return res;
}

- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)dataType {
    if (!data || !dataType) return NO;
    [_dataByType setObject:data forKey:dataType];
    if (_items.count == 0) {
        [_items addObject:[NSMutableDictionary dictionary]];
    }
    [_items[0] setObject:data forKey:dataType];
    return YES;
}

- (NSData *)dataForType:(NSPasteboardType)dataType {
    if (!dataType) return nil;
    return [_dataByType objectForKey:dataType];
}

- (id)propertyListForType:(NSPasteboardType)dataType {
    NSData *d = [self dataForType:dataType];
    if (!d) return nil;
    id unarchived = [NSKeyedUnarchiver unarchiveObjectWithData:d];
    if (unarchived) return unarchived;
    return [self stringForType:dataType];
}

- (BOOL)canReadItemWithDataConformingToTypes:(NSArray<NSString *> *)types {
    for (NSString *t in types) {
        if ([_dataByType objectForKey:t] != nil) return YES;
    }
    return NO;
}

- (BOOL)writeObjects:(NSArray<id<NSPasteboardWriting>> *)objects {
    if (!objects) return NO;
    for (id<NSPasteboardWriting> obj in objects) {
        NSMutableDictionary<NSString *, NSData *> *itemDict = [NSMutableDictionary dictionary];
        NSArray<NSPasteboardType> *types = [obj writableTypesForPasteboard:self];
        for (NSPasteboardType t in types) {
            id plist = [obj pasteboardPropertyListForType:t];
            NSData *data = nil;
            if ([plist isKindOfClass:[NSData class]]) {
                data = (NSData *)plist;
            } else if ([plist isKindOfClass:[NSString class]]) {
                const char *s = [(NSString *)plist UTF8String];
                data = [NSData dataWithBytes:s length:strlen(s)];
            } else if (plist) {
                data = [NSKeyedArchiver archivedDataWithRootObject:plist];
            }
            if (data) {
                [itemDict setObject:data forKey:t];
                [_dataByType setObject:data forKey:t];
            }
        }
        [_items addObject:itemDict];
    }
    return YES;
}

- (NSArray *)readObjectsForClasses:(NSArray<Class> *)classArray options:(NSDictionary *)options {
    (void)options;
    NSMutableArray *result = [NSMutableArray array];
    if (!classArray) return result;

    for (NSDictionary<NSString *, NSData *> *itemDict in _items) {
        for (NSUInteger c = 0; c < classArray.count; c++) {
            Class cls = (Class)classArray[c];
            if ([cls respondsToSelector:@selector(readableTypesForPasteboard:)]) {
                NSArray<NSPasteboardType> *rtypes = [(id)cls readableTypesForPasteboard:self];
                BOOL matched = NO;
                for (NSPasteboardType t in rtypes) {
                    NSData *data = itemDict[t];
                    if (data) {
                        id obj = nil;
                        NSPasteboardReadingOptions ro = NSPasteboardReadingAsData;
                        if ([cls respondsToSelector:@selector(readingOptionsForType:pasteboard:)]) {
                            ro = [(id)cls readingOptionsForType:t pasteboard:self];
                        }
                        if (ro & NSPasteboardReadingAsKeyedArchive) {
                            /* the class is decoded from an archive (initWithCoder:) */
                            obj = [NSKeyedUnarchiver unarchivedObjectOfClass:cls fromData:data error:nil];
                        } else {
                            obj = [(id<NSPasteboardReading>)[cls alloc] initWithPasteboardPropertyList:data ofType:t];
                        }
                        if (obj) {
                            [result addObject:obj];
                            matched = YES;
                            break;
                        }
                    }
                }
                if (matched) break;
            }
        }
    }
    return result;
}

@end
