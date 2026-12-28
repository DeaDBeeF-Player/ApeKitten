/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSClipView and NSScrollView, over the peer of a scroll view (backend/_crb_container.h); no toolkit header or type */

#import "_CRContainers.h"
#import "_CRTables.h"
#import "_CRViewLayout.h"
#import "backend/_crb_app.h"
#import <math.h>
#import <objc/runtime.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSScrollView (CRClipView)
- (NSRect)_clipFrame;
- (void)_crScrollToOrigin:(NSPoint)origin;
- (NSPoint)_constrainedOrigin:(NSPoint)origin;
- (BOOL)_constrainScroll;
- (void)_constrainNewSize;
- (void)_documentFollowsClip;
- (void)_placeTableHeader;
- (NSPoint)_tableScrollOffset;
- (void)_syncPeerScrollers;
@end

/* A text view may scroll itself (backend/_crb_textview.h): it knows then what of it shows */
@interface NSTextView (CRVisibleRect)
- (BOOL)_crVisibleRect:(NSRect *)visible;
@end

static BOOL _cr_self_scrolled(NSView *document, NSRect *visible) {
    return [document isKindOfClass:[NSTextView class]] && [(NSTextView *)document _crVisibleRect:visible];
}

/* The part of the document which shows, in the document's coordinates */
static BOOL _cr_visible_rect(NSScrollView *scroll, NSRect *visible) {
    NSView *document = scroll.documentView;
    if (_cr_self_scrolled(document, visible)) return YES;
    NSPoint offset;
    if (!document || ![scroll _peer] || !_crb_scroll_view_offset([scroll _peer], &offset)) return NO;
    NSSize size = [scroll _clipFrame].size;
    offset.y -= [scroll _tableHeaderHeight]; /* (the scrolled area begins with the room for the header) */
    CGFloat y = document.isFlipped ? offset.y : document.frame.size.height - offset.y - size.height;
    /* (a document which is lower than what shows is at its bottom, or at its top in a clip view flipped by a subclass) */
    if (y < 0.0 && !document.isFlipped && !scroll.contentView.isFlipped) y = 0.0;
    *visible = NSMakeRect(offset.x, y, size.width, size.height);
    return YES;
}

void _CRScrollViewScrolled(NSView *view) {
    if (![view isKindOfClass:[NSScrollView class]] || ![(NSScrollView *)view _constrainScroll]) return;
    [(NSScrollView *)view _placeTableHeader];
    NSClipView *clip = [(NSScrollView *)view contentView];
    if (clip.postsBoundsChangedNotifications) {
        [NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification object:clip];
    }
    [(NSScrollView *)view _crUserScrolled];
}

NSString *const NSScrollViewWillStartLiveScrollNotification = @"NSScrollViewWillStartLiveScrollNotification";
NSString *const NSScrollViewDidLiveScrollNotification = @"NSScrollViewDidLiveScrollNotification";
NSString *const NSScrollViewDidEndLiveScrollNotification = @"NSScrollViewDidEndLiveScrollNotification";

/* The part which shows got another size (the backend knows it from its scrollers): views which follow it are told as
   they are of a frame change */
void _CRScrollViewViewportChanged(NSView *view) {
    if (![view isKindOfClass:[NSScrollView class]]) return;
    [NSNotificationCenter.defaultCenter postNotificationName:NSViewFrameDidChangeNotification object:view];
    [(NSScrollView *)view _documentFollowsClip];
    [(NSScrollView *)view _constrainNewSize];
}

@implementation NSClipView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) _clipsToBounds = YES;
    return self;
}

/* What shows of the scroll view, moved by how far the document is scrolled. (Not through the peers: a text which scrolls
   itself does not tell them.) */
- (NSRect)visibleRect {
    NSScrollView *scroll = [_superview isKindOfClass:[NSScrollView class]] ? (NSScrollView *)_superview : nil;
    if (!scroll || !self.window) return [super visibleRect];
    if (self.isHiddenOrHasHiddenAncestor) return NSZeroRect;
    NSRect bounds = self.bounds, frame = self.frame, shown = scroll.visibleRect;
    shown.origin.x += bounds.origin.x - frame.origin.x;
    shown.origin.y = self.isFlipped == scroll.isFlipped ? shown.origin.y - frame.origin.y + bounds.origin.y
                                                        : NSMaxY(frame) - NSMaxY(shown) + bounds.origin.y;
    return self.clipsToBounds ? NSIntersectionRect(shown, bounds) : shown;
}

/* As in AppKit it is flipped when its document is; a subclass may say more */
- (BOOL)isFlipped { return self.documentView.isFlipped; }

/* The scroll view's own: the part of it which shows the document */
- (NSRect)frame {
    return [_superview isKindOfClass:[NSScrollView class]] ? [(NSScrollView *)_superview _clipFrame] : [super frame];
}
/* As in AppKit the origin is how far the document is scrolled: the clip view has the coordinates of its document (see
   _cr_space in NSView.m), counted from the top when one of them is flipped */
- (NSRect)bounds {
    NSSize size = self.frame.size;
    NSRect visible;
    if (![_superview isKindOfClass:[NSScrollView class]] || !_cr_visible_rect((NSScrollView *)_superview, &visible)) {
        return NSMakeRect(0, 0, size.width, size.height);
    }
    NSView *document = [(NSScrollView *)_superview documentView];
    if (self.isFlipped && !document.isFlipped) visible.origin.y = document.frame.size.height - NSMaxY(visible);
    return NSMakeRect(visible.origin.x, visible.origin.y, size.width, size.height);
}
/* (kept to the document, as in AppKit) */
- (void)setBoundsOrigin:(NSPoint)newOrigin {
    if ([_superview isKindOfClass:[NSScrollView class]]) newOrigin = [(NSScrollView *)_superview _constrainedOrigin:newOrigin];
    [self scrollToPoint:newOrigin];
}
- (NSRect)constrainBoundsRect:(NSRect)proposedBounds {
    NSScrollView *scroll = [_superview isKindOfClass:[NSScrollView class]] ? (NSScrollView *)_superview : nil;
    NSSize size = self.documentView.frame.size;
    /* what shows of a table begins below its header: the first row can be there */
    CGFloat top = scroll ? -[scroll _tableHeaderHeight] : 0.0;
    NSPoint origin = proposedBounds.origin;
    origin.x = fmax(fmin(origin.x, size.width - proposedBounds.size.width), 0.0);
    origin.y = fmax(fmin(origin.y, size.height - proposedBounds.size.height), top);
    return NSMakeRect(origin.x, origin.y, proposedBounds.size.width, proposedBounds.size.height);
}
- (NSRect)documentVisibleRect {
    NSRect visible;
    if ([_superview isKindOfClass:[NSScrollView class]] && _cr_visible_rect((NSScrollView *)_superview, &visible)) {
        return visible;
    }
    return self.bounds;
}
/* (AppKit goes beyond the document too, until the next change of a size; the scrolled areas of the toolkits do not) */
- (void)scrollToPoint:(NSPoint)newOrigin {
    if ([_superview isKindOfClass:[NSScrollView class]]) [(NSScrollView *)_superview _crScrollToOrigin:newOrigin];
}
/* It has no widget and no subviews: the document is found through the scroll view, whose coordinates the point has */
- (NSView *)hitTest:(NSPoint)point {
    if (![_superview isKindOfClass:[NSScrollView class]] || [(NSScrollView *)_superview contentView] != self) {
        return [super hitTest:point];
    }
    if (self.isHidden || !NSPointInRect(point, self.frame)) return nil;
    NSView *document = [(NSScrollView *)_superview documentView];
    return [document hitTest:[self convertPoint:point fromView:_superview]] ?: self;
}
@end

/* --- The header of a table ---
   As in AppKit the header is not in the table, whose coordinates begin at its first row: it is in a clip view of its
   own, which lies over the top of what shows of the table, and the table can be scrolled until its top is just below
   it. The peer of a scroll view scrolls one peer. That is the table's when it has no header; else it is the one of a
   holder, a view which no program sees, with room for the header above the table. The header clip view is in it too and
   goes to the top of what shows with every scroll. The table's superview is that of any document. */

@implementation _CRTableHeaderClipView

- (BOOL)isFlipped { return YES; }

/* In the scroll view, over its clip view (whose coordinates count from the bottom in a subclass which is not flipped) */
- (NSRect)frame {
    if (![_superview isKindOfClass:[NSScrollView class]]) return [super frame];
    NSScrollView *scroll = (NSScrollView *)_superview;
    NSRect r = [scroll _clipFrame];
    CGFloat height = [scroll _tableHeaderHeight];
    if (!scroll.isFlipped) r.origin.y = NSMaxY(r) - height;
    r.size.height = height;
    return r;
}

/* The header scrolls sideways with the table */
- (NSRect)bounds {
    NSSize size = self.frame.size;
    CGFloat x = [_superview isKindOfClass:[NSScrollView class]] ? [(NSScrollView *)_superview _tableScrollOffset].x : 0.0;
    return NSMakeRect(x, 0, size.width, size.height);
}

- (NSRect)documentVisibleRect { return self.bounds; }

- (void)scrollToPoint:(NSPoint)newOrigin { (void)newOrigin; }

/* (a header which got another height has it at once; this view has it with the next -tile of the scroll view) */
- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    (void)H;
    for (NSView *view in [_subviews copy]) {
        int height = (int)view->_frame.size.height;
        if (height > 0) [view _allocateInParentX:0 y:0 width:W height:height];
    }
}

@end

@interface _CRTableHolderView : NSView {
@public
    __weak NSScrollView *_scroll;
    NSTableView *_table;
    _CRTableHeaderClipView *_headerClip;
}
@end

@implementation _CRTableHolderView

- (BOOL)isFlipped { return YES; }

- (void)_measureOwnLayoutVertical:(BOOL)vertical minimum:(int *)minimum natural:(int *)natural {
    *minimum = 0;
    *natural = 0;
    if (![_table _peer]) return;
    _crb_view_measure([_table _peer], vertical, -1, minimum, natural);
    if (!vertical) return;
    int header = (int)[_scroll _tableHeaderHeight];
    *minimum += header;
    *natural += header;
}

- (void)_placeHeaderClipWidth:(int)W {
    CGFloat height = [_scroll _tableHeaderHeight];
    if (height <= 0.0) return;
    [_headerClip _placeInParentX:0 y:(int)[_scroll _tableScrollOffset].y width:W height:(int)height];
}

- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    int header = (int)[_scroll _tableHeaderHeight];
    /* (the origin of its frame is its place in the clip view, not in this one) */
    [_table _allocateInParentX:0 y:header width:W height:H - header frameOrigin:NSZeroPoint];
    [self _placeHeaderClipWidth:W];
}

@end

@implementation NSScrollView {
    NSView *_documentView;
    NSClipView *_clipView;
    _CRTableHolderView *_holder; /* nil: the peer of the document itself is scrolled */
    int _headerHeight;          /* the room for the header of the table, 0 without one */
    BOOL _programmaticScroll;   /* the program is scrolling: the user is not */
    BOOL _liveScrolling;        /* between WillStart and DidEnd of a live scroll */
    NSUInteger _liveScrollGeneration;
    NSSize _clipSizeOfFrame;    /* what of us showed the document when it got its frame: its mask counts from there */
    BOOL _fitsWidth, _fitsHeight; /* the document has a size of its own, it does not fill what shows */
    BOOL _constraining;         /* scrolling to where the clip view wants to be (-constrainBoundsRect:) */
    BOOL _constrainScheduled;   /* it is asked for the new size soon */
    BOOL _constrainedLast;      /* the last scroll by the user was changed to that */
    NSPoint _toldOrigin;        /* where such a clip view was when its observers were told last */
}

/* --- The size of the document ---
   In AppKit a document view is as large as its frame or its constraints say, also when that is less than what shows;
   a table fills what shows. The toolkits' scrolled areas make their content fill what shows, so they are told of the
   axes on which it does not. */

/* A view whose size is its own: not a table, a text or a control, which fill what shows here */
static BOOL _cr_document_has_own_size(NSView *document) {
    return _crb_view_hosts_subviews([document _peer]) && ![document isKindOfClass:[NSTableView class]] &&
           ![document isKindOfClass:[NSTextView class]];
}

/* Its frame says the size, not constraints (a stack or grid without a frame is as large as its views) */
static BOOL _cr_document_has_frame(NSView *document) {
    if (!document.translatesAutoresizingMaskIntoConstraints) return NO;
    NSSize size = document->_designFrame.size;
    return size.width > 0.0 || size.height > 0.0 ||
           !([document isKindOfClass:[NSStackView class]] || [document isKindOfClass:[NSGridView class]]);
}

/* Constraints tie the size of the document to that of a view around it: size to size, or both of its edges */
static BOOL _cr_document_is_tied(NSView *document, BOOL vertical) {
    _CRAnchorKind size = vertical ? _CRAnchorHeight : _CRAnchorWidth;
    BOOL start = NO, end = NO;
    for (NSView *owner = document.superview; owner; owner = owner.superview) {
        for (NSLayoutConstraint *c in owner->_layoutConstraints) {
            NSView *first = c->_firstView, *second = c->_secondView;
            if (!c->_active || !c->_hasSecond || (first != document && second != document)) continue;
            _CRAnchorKind kind = first == document ? c->_firstKind : c->_secondKind;
            _CRAnchorKind other = first == document ? c->_secondKind : c->_firstKind;
            /* (the document is at least as large, not at most) */
            if (kind == size && other == size && (first == document ? c->_relation : -c->_relation) >= 0) return YES;
            if (kind == (vertical ? _CRAnchorTop : _CRAnchorLeading)) start = YES;
            if (kind == (vertical ? _CRAnchorBottom : _CRAnchorTrailing)) end = YES;
        }
    }
    return start && end;
}

/* Of a document with a frame: the axis is sizable and the document was as large as what showed, so it always is */
- (BOOL)_documentFollowsClipVertical:(BOOL)vertical {
    NSUInteger mask = _documentView.autoresizingMask;
    NSSize size = _documentView->_designFrame.size;
    if (vertical) {
        return (mask & (NSViewHeightSizable | NSViewMinYMargin | NSViewMaxYMargin)) == NSViewHeightSizable &&
               size.height == _clipSizeOfFrame.height;
    }
    return (mask & (NSViewWidthSizable | NSViewMinXMargin | NSViewMaxXMargin)) == NSViewWidthSizable &&
           size.width == _clipSizeOfFrame.width;
}

- (void)_documentGotFrame {
    _clipSizeOfFrame = [self _clipFrame].size;
    [self _syncDocument];
}

- (void)_syncDocument {
    NSView *document = _documentView;
    if (!_peer || !document) return;
    BOOL own = _cr_document_has_own_size(document);
    _fitsWidth = _fitsHeight = own;
    if (own && _cr_document_has_frame(document)) {
        _fitsWidth = ![self _documentFollowsClipVertical:NO];
        _fitsHeight = ![self _documentFollowsClipVertical:YES];
    } else if (own) {
        _fitsWidth = !_cr_document_is_tied(document, NO);
        _fitsHeight = !_cr_document_is_tied(document, YES);
    }
    [self _syncPeerScrollers];
    _crb_scroll_view_set_fit(_peer, _fitsWidth, _fitsHeight, !document.isFlipped && !_clipView.isFlipped);
    if (own) [document _invalidateAutoLayout];
}

- (BOOL)_documentFitsVertical:(BOOL)vertical {
    return vertical ? _fitsHeight : _fitsWidth;
}

- (BOOL)_documentSize:(CGFloat *)size vertical:(BOOL)vertical {
    NSView *document = _documentView;
    if (!document || !_cr_document_has_own_size(document) || !_cr_document_has_frame(document)) return NO;
    NSSize s = [document _designFrameAutoresizedFrom:_clipSizeOfFrame to:[self _clipFrame].size].size;
    if (vertical) *size = _fitsHeight ? s.height : 0.0;
    else *size = _fitsWidth ? s.width : 0.0;
    return YES;
}

/* What shows changed: a sizable document with a frame of another size changes with it. (From inside of the layout.) */
- (void)_documentFollowsClip {
    NSView *document = _documentView;
    if (!document || !_cr_document_has_own_size(document) || !_cr_document_has_frame(document)) return;
    NSUInteger mask = document.autoresizingMask;
    if (!(_fitsWidth && (mask & NSViewWidthSizable)) && !(_fitsHeight && (mask & NSViewHeightSizable))) return;
    __weak NSView *weak = document;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weak _invalidateAutoLayout];
    });
}

/* A live scroll ends when the user has not scrolled for a moment (the toolkits do not tell the end of a wheel turn) */
- (void)_crUserScrolled {
    if (_programmaticScroll) return;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    if (!_liveScrolling) {
        _liveScrolling = YES;
        [center postNotificationName:NSScrollViewWillStartLiveScrollNotification object:self];
    }
    [center postNotificationName:NSScrollViewDidLiveScrollNotification object:self];
    NSUInteger generation = ++_liveScrollGeneration;
    __weak NSScrollView *weakSelf = self;
    NSTimer *end = [NSTimer timerWithTimeInterval:0.15 repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        NSScrollView *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_liveScrolling || strongSelf->_liveScrollGeneration != generation) return;
        strongSelf->_liveScrolling = NO;
        [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewDidEndLiveScrollNotification
                                                          object:strongSelf];
    }];
    /* (also in a modal session, and while the mouse is tracked) */
    [NSRunLoop.mainRunLoop addTimer:end forMode:NSRunLoopCommonModes];
}

- (CRViewPeer)_createPeer {
    return _crb_scroll_view_create();
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _clipView = [[NSClipView alloc] initWithFrame:frameRect];
        [_clipView _setSuperview:self];
        [self _syncPolicies]; /* (as in AppKit it has no scrollers until the program asks for them) */
    }
    return self;
}

- (NSClipView *)contentView { return _clipView; }
- (void)setContentView:(NSClipView *)contentView {
    NSClipView *old = _clipView;
    _clipView = contentView;
    if (old && old != contentView && old->_superview == self) [old _setSuperview:nil];
    [_clipView _setSuperview:self];
    if (_clipView && _clipView.documentView) {
        self.documentView = _clipView.documentView;
    } else {
        [self _syncDocument]; /* (it may be flipped) */
    }
}
- (NSView *)documentView { return _documentView; }

/* The document view is not among the subviews: the focus of a control in it goes to that control, not to us */
- (NSView *)_deepestViewContainingPeer:(CRViewPeer)target {
    NSView *found = [_documentView _deepestViewContainingPeer:target];
    if (!found && _holder) found = [_holder->_headerClip _deepestViewContainingPeer:target];
    return found ?: [super _deepestViewContainingPeer:target];
}

- (void)setDocumentView:(NSView *)documentView {
    BOOL other = documentView != _documentView;
    if (other && _documentView && _documentView->_superview == self) [_documentView removeFromSuperview];
    _documentView = documentView;
    _clipView.documentView = documentView;
    /* (another one may come out of another view) */
    [documentView _moveToSuperview:self leaves:other arrives:NO];
    [self _takeHeaderHeight];
    if (_peer && ![self _holdTable]) {
        _crb_scroll_view_set_content(_peer, documentView ? [documentView _peer] : NULL);
    }
    if (documentView) [self _documentGotFrame];
}

/* The document leaves for another superview, or none: as in AppKit the scroll view has no document then */
- (void)willRemoveSubview:(NSView *)subview {
    [super willRemoveSubview:subview];
    if (subview != _documentView) return;
    _CRViewDropFocus(self.window, subview); /* (while its peer is still in the window) */
    if (_holder) [self _releaseTable];
    else if (_peer) _crb_scroll_view_set_content(_peer, NULL);
    _documentView = nil;
    _clipView.documentView = nil;
    [self _takeHeaderHeight];
}

- (NSArray<NSView *> *)_viewsBelow {
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    if (_clipView) [views addObject:_clipView];
    if (_documentView) [views addObject:_documentView];
    if (_holder) [views addObject:_holder->_headerClip];
    [views addObjectsFromArray:[super _viewsBelow]];
    return views;
}

- (NSTableHeaderView *)_tableHeader {
    return [_documentView isKindOfClass:[NSTableView class]] ? [(NSTableView *)_documentView headerView] : nil;
}

- (CGFloat)_tableHeaderHeight { return _headerHeight; }

- (int)_heightOfHeaderNow {
    NSTableHeaderView *header = [self _tableHeader];
    return header ? MAX((int)rint(header.frame.size.height), 0) : 0;
}

/* The room for the header is as high as the header is now, and the vertical scroller begins below it */
- (void)_takeHeaderHeight {
    _headerHeight = [self _heightOfHeaderNow];
    if (_peer) _crb_scroll_view_set_scroller_inset(_peer, _headerHeight);
}

- (BOOL)_holdsTable:(NSView *)view {
    return _holder && _holder->_table == view;
}

/* How far the scrolled area is scrolled */
- (NSPoint)_tableScrollOffset {
    NSPoint offset;
    return _peer && _crb_scroll_view_offset(_peer, &offset) ? offset : NSZeroPoint;
}

/* Puts a table which has a header into a holder; NO: the document needs none. (A table whose header goes stays in its
   holder: it would lose the focus on the way out.) */
- (BOOL)_holdTable {
    if (!_peer || (!_holder && ![self _tableHeader])) return NO;
    if (!_holder) {
        NSTableView *table = (NSTableView *)_documentView;
        CRViewPeer peer = [table _peer];
        if (!peer) return NO;
        NSWindow *window = table.window;
        NSResponder *first = window.firstResponder;
        _holder = [[_CRTableHolderView alloc] initWithFrame:NSZeroRect];
        _holder->_scroll = self;
        _holder->_table = table;
        _holder->_headerClip = [[_CRTableHeaderClipView alloc] initWithFrame:NSZeroRect];
        [_holder->_headerClip _setSuperview:self];
        /* (so that their peers leave the holder's when it goes) */
        [_holder->_subviews addObject:table];
        [_holder->_subviews addObject:_holder->_headerClip];
        if (_crb_view_is_scrolled_content(peer)) _crb_scroll_view_set_content(_peer, NULL);
        if (_crb_view_parent(peer)) _crb_view_remove_from_parent(peer);
        _crb_view_add_child([_holder _peer], peer);
        _crb_view_add_child([_holder _peer], [_holder->_headerClip _peer]);
        _crb_scroll_view_set_content(_peer, [_holder _peer]);
        /* a header which is set in a table with the focus: the table's peer was in no window for a moment */
        NSView *focused = [first isKindOfClass:[NSView class]] ? (NSView *)first : nil;
        while (focused && focused != table) focused = focused.superview;
        if (focused) {
            if (first != window.firstResponder) [window makeFirstResponder:first];
            /* (also when it still is: the toolkit may move the focus on later, from the peer which went) */
            CRViewPeer focus = [(NSView *)first _peer];
            if (focus) _crb_view_grab_focus(focus);
        }
    }
    NSTableHeaderView *header = [self _tableHeader];
    for (NSView *old in _holder->_headerClip.subviews) {
        if (old != header) [old removeFromSuperview];
    }
    if (header && header.superview != _holder->_headerClip) [_holder->_headerClip addSubview:header];
    _holder->_headerClip.documentView = header;
    _crb_view_set_visible([_holder->_headerClip _peer], _headerHeight > 0);
    /* the toolkit would scroll to the top of the table, which leaves its first row under the header */
    _crb_scroll_view_set_scrolls_to_focus(_peer, header == nil);
    _crb_view_queue_layout([_holder _peer]);
    return YES;
}

/* The table is no longer the document (or its header not in this scroll view) */
- (void)_releaseTable {
    if (!_holder) return;
    _CRTableHolderView *holder = _holder;
    _holder = nil;
    if (_peer) {
        _crb_scroll_view_set_scrolls_to_focus(_peer, YES);
        _crb_scroll_view_set_content(_peer, NULL);
    }
    for (NSView *view in holder->_headerClip.subviews) [view removeFromSuperview];
    [holder->_headerClip _setSuperview:nil];
    for (NSView *view in holder->_subviews) {
        if ([view _peer] && _crb_view_parent([view _peer]) == [holder _peer]) _crb_view_remove_from_parent([view _peer]);
    }
    [holder->_subviews removeAllObjects];
}

/* As in AppKit the table stays where it is scrolled to: a header lies over what showed at the top (also over the first
   row, unless the rows leave room for it). A table which was not laid out yet begins below its header. */
- (void)_tableHeaderChanged {
    NSRect shown, viewport;
    BOOL keep = _peer && _crb_scroll_view_viewport(_peer, &viewport) && _cr_visible_rect(self, &shown);
    BOOL was = _programmaticScroll;
    _programmaticScroll = YES;
    [self _takeHeaderHeight];
    if ([self _holdTable] && keep) {
        NSSize size = NSMakeSize(_documentView.frame.size.width,
                                 _documentView.intrinsicContentSize.height + _headerHeight);
        _crb_scroll_view_expect_content_size(_peer, size, viewport.size,
                                             NSMakePoint(shown.origin.x, shown.origin.y + _headerHeight));
    }
    _programmaticScroll = was;
}

- (void)tile {
    if (_headerHeight == [self _heightOfHeaderNow]) return;
    [self _tableHeaderChanged];
    [(NSTableView *)_documentView _heightsChanged]; /* (how much is left for the rows) */
}

/* The table was scrolled: the header stays at the top of what shows. At once, for the points which a program converts
   now, and with the layout, for a toolkit which places it only there. */
- (void)_placeTableHeader {
    if (!_holder) return;
    int w = 0, h = 0;
    _crb_view_size([_holder _peer], &w, &h);
    if (w > 1 && h > 1) {
        [_holder _placeHeaderClipWidth:w];
        _crb_view_was_placed([_holder->_headerClip _peer]);
    } else {
        _crb_view_queue_place([_holder _peer]);
    }
    /* (the backend has the scrolled peer painted again, which is the holder) */
    if (!_crb_scroll_view_moves_picture()) [_holder->_table setNeedsDisplay:YES];
}

- (NSRect)documentVisibleRect {
    NSRect visible;
    return _cr_visible_rect(self, &visible) ? visible : self.bounds;
}

- (void)_crScrollPoint:(NSPoint)point inView:(NSView *)view {
    if (!_peer || !_documentView) return;
    NSPoint origin = [view convertPoint:point toView:_documentView];
    /* as in AppKit the point goes to the origin of the clip view's bounds: the top left of what shows when the clip view
       is flipped (as with a flipped document), else the bottom left */
    if (!_documentView.isFlipped && _clipView.isFlipped) origin.y = _documentView.frame.size.height - origin.y;
    [self _crScrollToOrigin:[self _constrainedOrigin:origin]];
}

/* The origin which the bounds of the clip view get, in its coordinates: those of the document, but counted from the top
   of a document which is not flipped when a subclass of the clip view is (that needs no height: the document may not be
   laid out yet) */
- (void)_crScrollToOrigin:(NSPoint)origin {
    if (!_documentView.isFlipped && !_clipView.isFlipped) {
        origin.y = _documentView.frame.size.height - origin.y - [self _clipFrame].size.height;
    }
    [self _crScrollToOffset:origin];
}

/* --- What a subclass of the clip view says about where it is scrolled to (-constrainBoundsRect:) ---
   A plain one is not asked: the backend keeps to the document, with the size which that has by then. */

- (BOOL)_clipViewConstrains {
    SEL sel = @selector(constrainBoundsRect:);
    return _clipView && _documentView && class_getMethodImplementation(object_getClass(_clipView), sel) !=
                                             class_getMethodImplementation([NSClipView class], sel);
}

- (NSPoint)_constrainedOrigin:(NSPoint)origin {
    if (![self _clipViewConstrains]) return origin;
    NSSize size = [self _clipFrame].size;
    return [_clipView constrainBoundsRect:NSMakeRect(origin.x, origin.y, size.width, size.height)].origin;
}

/* Scrolls to where the clip view wants to be, without telling of it; NO: it is there */
- (BOOL)_constrainShown {
    if (_constraining || ![self _clipViewConstrains]) return NO;
    NSPoint now = _clipView.bounds.origin, wanted = [self _constrainedOrigin:now];
    if (NSEqualPoints(now, wanted)) return NO;
    _constraining = YES;
    [self _crScrollToOrigin:wanted];
    _constraining = NO;
    return !NSEqualPoints(now, _clipView.bounds.origin);
}

/* The content was scrolled. If the user did it, the clip view may go elsewhere, before anything is painted or told. NO:
   nobody is told, because it is a step on the way, or because it went back to where it was. */
- (BOOL)_constrainScroll {
    if (![self _clipViewConstrains]) return YES;
    if (_constraining) return NO;
    BOOL moved = !_programmaticScroll && [self _constrainShown];
    NSPoint now = _clipView.bounds.origin, before = _toldOrigin;
    /* (a toolkit may tell once more of a scroll which was changed from inside of its report: GTK does) */
    BOOL again = !moved && _constrainedLast && NSEqualPoints(now, before);
    _constrainedLast = moved;
    _toldOrigin = now;
    if (again) return NO;
    return !moved || !NSEqualPoints(now, before);
}

/* What shows has another size: the clip view may want to be elsewhere, which is no scrolling by the user. It is asked once
   the layout is done: a toolkit may tell of the width before the height is known (GTK 3 does), and an origin which counts
   from the bottom, chosen with the old height, would be another place with the new one. */
- (void)_constrainNewSize {
    if (_constrainScheduled || ![self _clipViewConstrains]) return;
    _constrainScheduled = YES;
    __weak NSScrollView *weakSelf = self;
    _crb_app_perform_when_idle(^{ [weakSelf _constrainSizeNow]; });
}

- (void)_constrainSizeNow {
    _constrainScheduled = NO;
    if (![self _constrainShown]) return;
    BOOL was = _programmaticScroll;
    _programmaticScroll = YES;
    _CRScrollViewScrolled(self);
    _programmaticScroll = was;
}

/* The point of the document, from its top left, which goes to the top left of what shows */
- (void)_crScrollToOffset:(NSPoint)offset {
    if (!_peer || !_documentView) return;
    offset.y += [self _tableHeaderHeight];
    BOOL was = _programmaticScroll;
    _programmaticScroll = YES; /* (the backend tells of the change at once, from inside) */
    _crb_scroll_view_scroll_to(_peer, offset);
    _programmaticScroll = was;
}

- (NSSize)contentSize {
    return [self _clipFrame].size;
}

/* A groove is a dark and a light line, the other borders are one line */
static int _cr_border_width(NSUInteger type) {
    return type == NSNoBorder ? 0 : type == NSGrooveBorder ? 2 : 1;
}

/* As in AppKit, whatever the document is */
- (BOOL)isFlipped { return YES; }

/* In the scroll view's coordinates (a subclass may count from the bottom) */
- (NSRect)_clipFrame {
    NSSize size = self.bounds.size;
    NSRect r;
    if (_peer && _crb_scroll_view_viewport(_peer, &r)) {
        if (!self.isFlipped) r.origin.y = size.height - r.origin.y - r.size.height;
        return r;
    }
    CGFloat border = _cr_border_width(_borderType);
    return NSMakeRect(border, border, fmax(size.width - 2 * border, 0), fmax(size.height - 2 * border, 0));
}

- (void)reflectScrolledClipView:(NSClipView *)cView {
    (void)cView;
}

- (void)_syncPolicies {
    /* a table's least width depends on whether it can scroll sideways */
    if ([_documentView isKindOfClass:[NSTableView class]]) [(NSTableView *)_documentView _columnLayoutChanged];
    if (_peer) [self _syncPeerScrollers];
}

- (void)_syncPeerScrollers {
    _crb_scroll_view_set_scrollers(_peer, _hasHorizontalScroller, _hasVerticalScroller, [self _documentScrollsSideways]);
}

/* As in AppKit also without a horizontal scroller. Not a document which fills the width of what shows then: a text, a
   control, or a view which constraints tie to the clip view, and which AppKit makes as wide as that is too. */
- (BOOL)_documentScrollsSideways {
    return _hasHorizontalScroller || _fitsWidth || [_documentView isKindOfClass:[NSTableView class]];
}

- (void)setHasVerticalScroller:(BOOL)flag { _hasVerticalScroller = flag; [self _syncPolicies]; }
- (void)setHasHorizontalScroller:(BOOL)flag { _hasHorizontalScroller = flag; [self _syncPolicies]; }
- (void)setBorderType:(NSUInteger)borderType {
    _borderType = borderType;
    if ([_documentView isKindOfClass:[NSTableView class]]) [(NSTableView *)_documentView _heightsChanged]; /* its margins */
    if (_peer) {
        _crb_scroll_view_set_border(_peer, _cr_border_width(borderType));
    }
}

- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (hit != self) return hit;
    NSPoint local = [self convertPoint:point fromView:self.superview];
    if ([self _tableHeaderHeight] > 0.0 && _holder) {
        /* the header lies over the table */
        NSView *headerHit = [_holder->_headerClip hitTest:local];
        if (headerHit) return headerHit;
    }
    /* what is in the document, the document, or beside it the clip view, as in AppKit */
    return [_clipView hitTest:local] ?: self;
}

/* The document and the header of a table are not among the subviews (as for -hitTest:): their cursor rects count where
   they show, the header's first */
- (NSCursor *)_cursorAtPoint:(NSPoint)point {
    NSPoint local;
    if (![self _getLocalPoint:&local fromSuperviewPoint:point]) return nil;
    if (_documentView && NSPointInRect(local, [self _clipFrame])) {
        if (_holder && [self _tableHeaderHeight] > 0.0) {
            NSView *header = _holder->_headerClip;
            NSPoint inHeader;
            if ([header _getLocalPoint:&inHeader fromSuperviewPoint:local]) return [header _cursorAtPoint:local];
        }
        NSPoint inClip = [_documentView.superview convertPoint:local fromView:self];
        NSCursor *cursor = [_documentView _cursorAtPoint:inClip];
        if (cursor) return cursor;
    }
    return [super _cursorAtPoint:point];
}

@end
