/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSBox: a line for NSBoxSeparator, a view (it hosts subviews and draws) for every other type */

#import "_CRControls.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* Where the parts of a box are: how far its border and its content view are from the edges, and the bottom of the title */
typedef struct {
    CGFloat borderTop, borderBottom;
    CGFloat contentSide, contentTop, contentBottom;
    CGFloat titleY;
} _CRBoxMetrics;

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
        _title = @"Title"; /* (AppKit's default) */
        _titlePosition = NSAtTop;
        _titleFont = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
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
    [self _titleChanged];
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
    if (_registeredDraggedTypes.count > 0) {
        _crb_view_register_drag_types(_peer, (__bridge void *)self, _registeredDraggedTypes);
    }
    [self _applyToolTipToPeer];
    [self _layerOpacityChanged];
    [self _invalidateAutoLayout];
}

- (void)setFillColor:(NSColor *)color { _fillColor = color; [self setNeedsDisplay:YES]; }
- (void)setBorderColor:(NSColor *)color { _borderColor = color; [self setNeedsDisplay:YES]; }
- (void)setBorderWidth:(CGFloat)width { _borderWidth = width; [self setNeedsDisplay:YES]; }
- (void)setCornerRadius:(CGFloat)radius { _cornerRadius = radius; [self setNeedsDisplay:YES]; }

/* --- The title --- */

- (void)setTitle:(NSString *)title {
    _title = [title copy] ?: @"";
    [self _titleChanged];
}

- (void)setTitlePosition:(NSTitlePosition)titlePosition {
    _titlePosition = titlePosition;
    [self _titleChanged];
}

- (void)setTitleFont:(NSFont *)titleFont {
    _titleFont = titleFont ?: [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    [self _titleChanged];
}

- (void)_titleChanged {
    [self _updateContentConstraints];
    [self _invalidateAutoLayout];
    [self setNeedsDisplay:YES];
}

/* A custom box has a title but does not show it, as in AppKit */
- (BOOL)_showsTitle {
    return _titlePosition != NSNoTitle && _boxType != NSBoxSeparator && _boxType != NSBoxCustom;
}

- (NSDictionary *)_titleAttributes {
    return @{ NSFontAttributeName: _titleFont, NSForegroundColorAttributeName: [NSColor labelColor] };
}

/* The text with two points on either side, in a line as high as that of a label (14 points at 11, 16 at 13) */
- (NSSize)_titleSize {
    NSSize text = [(_title.length ? _title : @" ") sizeWithAttributes:[self _titleAttributes]];
    CGFloat line = floor(_titleFont.pointSize * 16.0 / 13.0 + 0.5);
    return NSMakeSize(_title.length ? text.width + 4.0 : 8.0, fmax(ceil(text.height), line));
}

/* Measured on macOS, for title fonts of 11, 13 and 20 points and margins from 0 to 20 */
- (_CRBoxMetrics)_metrics {
    _CRBoxMetrics m = { 0 };
    CGFloat side = _contentViewMargins.width, margin = _contentViewMargins.height;
    if (_boxType == NSBoxCustom) {
        side += 1.0;
        margin += 1.0;
    } else if (_boxType == NSBoxOldStyle) {
        side += 2.0;
        margin += 2.0;
    }
    m.contentSide = side;
    m.contentTop = m.contentBottom = margin;
    if (![self _showsTitle]) return m;

    CGFloat height = [self _titleSize].height;
    CGFloat border;  /* the border from the edge the title is at */
    CGFloat title;   /* the title from that edge */
    CGFloat content; /* the content view from that edge */
    BOOL inside = _titlePosition == NSBelowTop || _titlePosition == NSAboveBottom;
    if (_boxType == NSBoxOldStyle) {
        BOOL across = _titlePosition == NSAtTop || _titlePosition == NSAtBottom; /* the title is on the line */
        border = inside ? 0.0 : across ? floor(height / 2.0) : height + 1.0;
        title = inside ? 3.0 : 0.0;
        content = inside ? fmax(height + 6.0, margin) : fmax(height + 3.0, border + margin);
    } else {
        border = inside ? 0.0 : height - 2.0;
        title = inside ? -2.0 : 0.0;
        content = inside ? fmax(height - 4.0, margin) : border + margin;
    }
    if (_titlePosition >= NSAboveBottom) {
        m.borderBottom = border;
        m.contentBottom = content;
        m.titleY = title;
    } else {
        m.borderTop = border;
        m.contentTop = content;
        m.titleY = self.bounds.size.height - height - title;
    }
    return m;
}

- (CGFloat)_titleX {
    return _boxType == NSBoxOldStyle ? 9.0 : 7.0;
}

- (NSRect)titleRect {
    if (![self _showsTitle]) return NSZeroRect;
    NSSize size = [self _titleSize];
    return NSMakeRect([self _titleX], [self _metrics].titleY, fmin(size.width, self.bounds.size.width), size.height);
}

- (NSRect)borderRect {
    NSRect b = self.bounds;
    _CRBoxMetrics m = [self _metrics];
    return NSMakeRect(0.0, m.borderBottom, b.size.width, b.size.height - m.borderTop - m.borderBottom);
}

- (NSSize)_titleIntrinsicSize {
    if (![self _showsTitle]) return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
    NSSize size = [self _titleSize];
    return NSMakeSize(ceil([self _titleX] + size.width), size.height);
}

- (NSSize)_emptySize {
    if (![self _showsTitle]) return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
    NSSize size = [self _titleIntrinsicSize];
    _CRBoxMetrics m = [self _metrics];
    return NSMakeSize(fmax(size.width, 2.0 * m.contentSide), fmax(size.height, m.contentTop + m.contentBottom));
}

/* The box around the subviews of its content view, which stay where they are on the screen, wide enough for the title */
- (void)sizeToFit {
    if (_boxType == NSBoxSeparator) return;
    NSView *content = self.contentView;
    NSRect all = content.subviews.count > 0 ? content.subviews[0].frame : NSZeroRect;
    for (NSView *sub in content.subviews) {
        NSRect f = sub.frame;
        CGFloat right = fmax(NSMaxX(all), NSMaxX(f)), top = fmax(NSMaxY(all), NSMaxY(f));
        all.origin = NSMakePoint(fmin(all.origin.x, f.origin.x), fmin(all.origin.y, f.origin.y));
        all.size = NSMakeSize(right - all.origin.x, top - all.origin.y);
    }
    NSRect old = self.frame;
    _CRBoxMetrics m = [self _metrics];
    CGFloat below = all.origin.y; /* what goes away under the subviews */
    if (content.isFlipped && content.subviews.count > 0) {
        below = old.size.height - m.contentTop - m.contentBottom - NSMaxY(all);
    }

    NSRect frame;
    frame.size.width = all.size.width + 2.0 * m.contentSide;
    if ([self _showsTitle]) frame.size.width = fmax(frame.size.width, [self _titleSize].width + 20.0);
    frame.size.height = all.size.height + m.contentTop + m.contentBottom;
    frame.origin.x = old.origin.x + all.origin.x;
    frame.origin.y = old.origin.y + (self.superview.isFlipped ? old.size.height - below - frame.size.height : below);

    /* (the content view first: its size changes the frames of subviews with a mask) */
    content.frame = NSMakeRect(m.contentSide, m.contentBottom, frame.size.width - 2.0 * m.contentSide, all.size.height);
    for (NSView *sub in content.subviews) {
        NSRect f = sub.frame;
        sub.frameOrigin = NSMakePoint(f.origin.x - all.origin.x, f.origin.y - all.origin.y);
    }
    self.frame = frame;
}

/* --- The content --- */

/* The view inside the box, there from the start (made when asked for); it fills the box, inset by the margins and, on
   its side, the title */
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
    _contentConstraints = @[
        [view.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:self.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        /* the box is no smaller than its title */
        [view.widthAnchor constraintGreaterThanOrEqualToConstant:0.0],
        [view.heightAnchor constraintGreaterThanOrEqualToConstant:0.0],
    ];
    _contentConstraints[4].priority = _contentConstraints[5].priority = NSLayoutPriorityDefaultHigh;
    [self _updateContentConstraints];
    [NSLayoutConstraint activateConstraints:_contentConstraints];
}

- (void)setContentViewMargins:(NSSize)margins {
    _contentViewMargins = margins;
    [self _updateContentConstraints];
}

- (void)_updateContentConstraints {
    if (!_contentConstraints) return;
    _CRBoxMetrics m = [self _metrics];
    NSSize empty = [self _emptySize];
    _contentConstraints[0].constant = m.contentSide;
    _contentConstraints[1].constant = -m.contentSide;
    _contentConstraints[2].constant = m.contentTop;
    _contentConstraints[3].constant = -m.contentBottom;
    _contentConstraints[4].constant = fmax(empty.width - 2.0 * m.contentSide, 0.0);
    _contentConstraints[5].constant = fmax(empty.height - m.contentTop - m.contentBottom, 0.0);
    /* the box places the content view in its own allocation, which GTK repeats only when the box is queued */
    if (_peer) _crb_view_queue_layout(_peer);
    [self _invalidateAutoLayout];
}

/* Background and border of a box which is not a separator. Primary and Secondary are a faint panel (the text colour
   at a few percent over what is behind) with a hairline border, OldStyle only the border, Custom what the program set.
   The colours which a subclass finds after super are those of AppKit: of the title if one shows, else of the border of an
   OldStyle box, or what a Custom box was given last (the fill, then the border); a Primary or Secondary panel leaves none. */
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (_boxType == NSBoxSeparator) return;
    BOOL panel = _boxType == NSBoxPrimary || _boxType == NSBoxSecondary;
    if (panel) [NSGraphicsContext saveGraphicsState];
    NSRect b = self.borderRect;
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
    [fill set];
    if (fill && fill.alphaComponent > 0.0) {
        [[NSBezierPath bezierPathWithRoundedRect:b xRadius:radius yRadius:radius] fill];
    }
    if (border && width > 0.0) {
        NSRect r = NSInsetRect(b, width / 2.0, width / 2.0);
        NSBezierPath *p;
        if (_boxType == NSBoxOldStyle && [self _showsTitle] &&
            (_titlePosition == NSAtTop || _titlePosition == NSAtBottom)) {
            /* the title is on the line, which leaves it out */
            NSRect t = self.titleRect;
            CGFloat near = _titlePosition == NSAtTop ? NSMaxY(r) : NSMinY(r);
            CGFloat far = _titlePosition == NSAtTop ? NSMinY(r) : NSMaxY(r);
            p = [NSBezierPath bezierPath];
            [p moveToPoint:NSMakePoint(fmin(NSMaxX(t), NSMaxX(r)), near)];
            [p lineToPoint:NSMakePoint(NSMaxX(r), near)];
            [p lineToPoint:NSMakePoint(NSMaxX(r), far)];
            [p lineToPoint:NSMakePoint(NSMinX(r), far)];
            [p lineToPoint:NSMakePoint(NSMinX(r), near)];
            [p lineToPoint:NSMakePoint(NSMinX(t), near)];
        } else {
            p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
        }
        p.lineWidth = width;
        [border set];
        [p stroke];
    }
    if (panel) [NSGraphicsContext restoreGraphicsState];
    if ([self _showsTitle] && _title.length > 0) {
        NSRect t = self.titleRect;
        [_title drawAtPoint:NSMakePoint(t.origin.x + 2.0, t.origin.y) withAttributes:[self _titleAttributes]];
    }
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    NSSize empty = [self _emptySize];
    BOOL titled = [self _showsTitle];
    if (outW) *outW = titled ? (int)ceil(empty.width) : 1;
    if (outH) *outH = titled ? (int)ceil(empty.height) : 2;
}

@end
