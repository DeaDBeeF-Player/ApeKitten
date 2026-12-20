/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSBox: a line for NSBoxSeparator, a view (it hosts subviews and draws) for every other type */

#import "_CRControls.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation NSBox {
    NSColor *_borderColor;
    NSView *_contentView;
    NSArray<NSLayoutConstraint *> *_contentConstraints;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _borderWidth = 1.0;
        _contentViewMargins = NSMakeSize(5.0, 5.0);
    }
    return self;
}

/* Until the program sets one, a box's border is the text colour: programs draw their dividers with it, faded */
- (NSColor *)borderColor {
    return _borderColor ?: [NSColor labelColor];
}

/* A new box is of the type NSBoxPrimary (0), a view; programs make it a separator after creating it */
- (void)setBoxType:(NSBoxType)type {
    if (type == _boxType) return;
    BOOL toLine = (type == NSBoxSeparator);
    if (toLine != (_boxType == NSBoxSeparator)) {
        CRViewPeer parent = _peer ? _crb_view_parent(_peer) : NULL;
        if (parent && !_crb_view_hosts_subviews(parent)) {
            NSLog(@"NSBox: the type cannot change between separator and another type once the box is in a %@",
                  _crb_view_kind_name(parent));
            return;
        }
        [self _replaceWidgetWithSeparator:toLine parent:parent];
    }
    _boxType = type;
    [self setContentViewMargins:_contentViewMargins];
    [self setNeedsDisplay:YES];
}

/* The widget of the other kind takes the place of the one the box has (the box is a separator or a view widget, which
   is not something one widget can be both). Programs change the type right after creating the box, before it is in a
   view; a box in a view widget is moved over. */
- (void)_replaceWidgetWithSeparator:(BOOL)separator parent:(CRViewPeer)parent {
    CRViewPeer old = _peer;
    if (!old) return;
    if (separator) {
        /* a line has no content: the subviews go (their widgets are inside the old widget) */
        for (NSView *sub in [_subviews copy]) [sub removeFromSuperview];
        _contentView = nil;
        _contentConstraints = nil;
    }
    CRViewPeer neu = separator ? _crb_separator_create() : [super _createPeer];
    _crb_box_replace_peer(old, neu, self, parent, _hidden, _requestedWidth, _requestedHeight);
    _peer = neu;
    [self _invalidateAutoLayout];
}

- (void)setFillColor:(NSColor *)color { _fillColor = color; [self setNeedsDisplay:YES]; }
- (void)setBorderColor:(NSColor *)color { _borderColor = color; [self setNeedsDisplay:YES]; }
- (void)setBorderWidth:(CGFloat)width { _borderWidth = width; [self setNeedsDisplay:YES]; }
- (void)setCornerRadius:(CGFloat)radius { _cornerRadius = radius; [self setNeedsDisplay:YES]; }

/* The view inside the box, there from the start (made when asked for); it fills the box, inset by the margins */
- (NSView *)contentView {
    if (!_contentView && _boxType != NSBoxSeparator) {
        self.contentView = [[NSView alloc] initWithFrame:NSZeroRect];
    }
    return _contentView;
}

- (void)setContentView:(NSView *)view {
    if (view == _contentView || _boxType == NSBoxSeparator) return;
    if (_contentConstraints) [NSLayoutConstraint deactivateConstraints:_contentConstraints];
    [_contentView removeFromSuperview];
    _contentView = view;
    _contentConstraints = nil;
    if (!view) return;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:view];
    NSSize m = [self _contentInsets];
    _contentConstraints = @[
        [view.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:m.width],
        [view.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-m.width],
        [view.topAnchor constraintEqualToAnchor:self.topAnchor constant:m.height],
        [view.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-m.height],
    ];
    [NSLayoutConstraint activateConstraints:_contentConstraints];
}

/* How far the content view is from the edges; a custom box keeps one point more than its margins, as in AppKit */
- (NSSize)_contentInsets {
    CGFloat extra = _boxType == NSBoxCustom ? 1.0 : 0.0;
    return NSMakeSize(_contentViewMargins.width + extra, _contentViewMargins.height + extra);
}

- (void)setContentViewMargins:(NSSize)margins {
    _contentViewMargins = margins;
    if (_contentConstraints.count == 4) {
        margins = [self _contentInsets];
        _contentConstraints[0].constant = margins.width;
        _contentConstraints[1].constant = -margins.width;
        _contentConstraints[2].constant = margins.height;
        _contentConstraints[3].constant = -margins.height;
        /* the box places the content view in its own allocation, which GTK repeats only when the box is queued */
        if (_peer) _crb_view_queue_layout(_peer);
        [self _invalidateAutoLayout];
    }
}

/* Background and border of a box which is not a separator. Primary and Secondary are a faint panel (the text colour
   at a few percent over what is behind) with a hairline border, OldStyle only the border, Custom what the program set. */
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (_boxType == NSBoxSeparator) return;
    NSRect b = self.bounds;
    NSColor *fill = nil, *border = nil;
    CGFloat width = 1.0, radius = 0.0;
    switch (_boxType) {
    case NSBoxPrimary:
        fill = [[NSColor labelColor] colorWithAlphaComponent:0.05];
        border = _borderColor ?: [NSColor separatorColor];
        radius = 4.0;
        break;
    case NSBoxSecondary:
        fill = [[NSColor labelColor] colorWithAlphaComponent:0.09];
        border = _borderColor ?: [NSColor separatorColor];
        radius = 4.0;
        break;
    case NSBoxOldStyle:
        border = _borderColor ?: [NSColor separatorColor];
        break;
    default: /* NSBoxCustom */
        fill = _fillColor;
        border = _borderColor ?: [NSColor separatorColor];
        width = _borderWidth;
        radius = _cornerRadius;
        break;
    }
    if (fill && fill.alphaComponent > 0.0) {
        [fill setFill];
        [[NSBezierPath bezierPathWithRoundedRect:b xRadius:radius yRadius:radius] fill];
    }
    if (border && width > 0.0) {
        NSRect r = NSInsetRect(b, width / 2.0, width / 2.0);
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
        p.lineWidth = width;
        [border setStroke];
        [p stroke];
    }
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 1;
    if (outH) *outH = 2;
}

@end
