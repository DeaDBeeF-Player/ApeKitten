/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSClipView and NSScrollView, over the peer of a scroll view (backend/_crb_container.h); no toolkit header or type */

#import "_CRContainers.h"
#import "_CRTables.h"
#import "_CRViewLayout.h"
#import <math.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSScrollView (CRClipView)
- (NSRect)_clipFrame;
- (void)_crScrollToOffset:(NSPoint)offset;
- (void)_documentFollowsClip;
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
    CGFloat y = document.isFlipped ? offset.y : document.frame.size.height - offset.y - size.height;
    /* (a document which is lower than what shows is at its bottom, or at its top in a clip view flipped by a subclass) */
    if (y < 0.0 && !document.isFlipped && !scroll.contentView.isFlipped) y = 0.0;
    *visible = NSMakeRect(offset.x, y, size.width, size.height);
    return YES;
}

void _CRScrollViewScrolled(NSView *view) {
    if (![view isKindOfClass:[NSScrollView class]]) return;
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
}

@implementation NSClipView
/* The scroll view's own: the part of it which shows the document */
- (NSRect)frame {
    return [_superview isKindOfClass:[NSScrollView class]] ? [(NSScrollView *)_superview _clipFrame] : [super frame];
}
- (NSRect)bounds {
    NSSize size = self.frame.size;
    return NSMakeRect(0, 0, size.width, size.height);
}
- (NSRect)documentVisibleRect {
    NSRect visible;
    if ([_superview isKindOfClass:[NSScrollView class]] && _cr_visible_rect((NSScrollView *)_superview, &visible)) {
        return visible;
    }
    return self.bounds;
}
- (void)scrollToPoint:(NSPoint)newOrigin {
    if (![_superview isKindOfClass:[NSScrollView class]]) return;
    NSScrollView *scroll = (NSScrollView *)_superview;
    NSView *document = scroll.documentView;
    /* In our coordinates. A plain clip view has those of its document; one which is flipped by a subclass counts from the
       top of a document which is not (that needs no height: the document may not be laid out yet) */
    if (self.isFlipped && document && !document.isFlipped) [scroll _crScrollToOffset:newOrigin];
    else [document scrollPoint:newOrigin];
}
@end

@implementation NSScrollView {
    NSView *_documentView;
    NSClipView *_clipView;
    BOOL _programmaticScroll;   /* the program is scrolling: the user is not */
    BOOL _liveScrolling;        /* between WillStart and DidEnd of a live scroll */
    NSUInteger _liveScrollGeneration;
    NSSize _clipSizeOfFrame;    /* what of us showed the document when it got its frame: its mask counts from there */
    BOOL _fitsWidth, _fitsHeight; /* the document has a size of its own, it does not fill what shows */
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
    [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        NSScrollView *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_liveScrolling || strongSelf->_liveScrollGeneration != generation) return;
        strongSelf->_liveScrolling = NO;
        [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewDidEndLiveScrollNotification
                                                          object:strongSelf];
    }];
}

- (CRViewPeer)_createPeer {
    return _crb_scroll_view_create();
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
    } else {
        [self _syncDocument]; /* (it may be flipped) */
    }
}
- (NSView *)documentView { return _documentView; }

/* The document view is not among the subviews: the focus of a control in it goes to that control, not to us */
- (NSView *)_deepestViewContainingPeer:(CRViewPeer)target {
    NSView *found = [_documentView _deepestViewContainingPeer:target];
    return found ?: [super _deepestViewContainingPeer:target];
}

- (void)setDocumentView:(NSView *)documentView {
    _documentView = documentView;
    _clipView.documentView = documentView;
    if (documentView) {
        [documentView _setSuperview:self];
    }
    if (_peer) {
        _crb_scroll_view_set_content(_peer, documentView ? [documentView _peer] : NULL);
    }
    if (documentView) [self _documentGotFrame];
}

- (NSRect)documentVisibleRect {
    NSRect visible;
    return _cr_visible_rect(self, &visible) ? visible : self.bounds;
}

- (void)_crScrollPoint:(NSPoint)point inView:(NSView *)view {
    if (!_peer || !_documentView) return;
    NSPoint offset = [view convertPoint:point toView:_documentView];
    /* the point goes to the top left of what shows of a flipped document, to the bottom left of another */
    if (!_documentView.isFlipped) offset.y = _documentView.frame.size.height - offset.y - [self _clipFrame].size.height;
    [self _crScrollToOffset:offset];
}

/* The point of the document, from its top left, which goes to the top left of what shows */
- (void)_crScrollToOffset:(NSPoint)offset {
    if (!_peer || !_documentView) return;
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
    if (!_peer) return;
    _crb_scroll_view_set_scrollers(_peer, _hasHorizontalScroller, _hasVerticalScroller);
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
    if (hit == self && _documentView) {
        /* (in the coordinates of the document's superview, the clip view) */
        NSPoint local = [_documentView.superview convertPoint:point fromView:self.superview];
        NSView *docHit = [_documentView hitTest:local];
        if (docHit) return docHit;
    }
    return hit;
}

@end
