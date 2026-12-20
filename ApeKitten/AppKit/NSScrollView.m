/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSClipView and NSScrollView, over the peer of a scroll view (backend/_crb_container.h); no toolkit header or type */

#import "_CRContainers.h"
#import "_CRTables.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSScrollView (CRClipView)
- (NSRect)_clipFrame;
@end

/* A text view may scroll itself (backend/_crb_textview.h): it knows then what of it shows */
@interface NSTextView (CRVisibleRect)
- (BOOL)_crVisibleRect:(NSRect *)visible;
@end

static BOOL _cr_self_scrolled(NSView *document, NSRect *visible) {
    return [document isKindOfClass:[NSTextView class]] && [(NSTextView *)document _crVisibleRect:visible];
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
    if ([_superview isKindOfClass:[NSScrollView class]] &&
        _cr_self_scrolled([(NSScrollView *)_superview documentView], &visible)) {
        return visible;
    }
    return self.bounds;
}
- (void)scrollToPoint:(NSPoint)newOrigin { (void)newOrigin; }
@end

@implementation NSScrollView {
    NSView *_documentView;
    NSClipView *_clipView;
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
        _crb_scroll_view_set_content(_peer, documentView ? [documentView _peer] : NULL);
    }
}

- (NSRect)documentVisibleRect {
    NSRect visible;
    return _cr_self_scrolled(_documentView, &visible) ? visible : self.bounds;
}

- (NSSize)contentSize {
    return [self _clipFrame].size;
}

/* In the scroll view's coordinates, from the bottom left */
- (NSRect)_clipFrame {
    NSSize size = self.bounds.size;
    NSRect r;
    if (_peer && _crb_scroll_view_viewport(_peer, &r)) {
        r.origin.y = size.height - r.origin.y - r.size.height;
        return r;
    }
    CGFloat border = _borderType != 0 ? 1.0 : 0.0;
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
    if (_peer) {
        _crb_scroll_view_set_border(_peer, borderType != 0);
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
