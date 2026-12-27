/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Drawing of strings: the attributes and where the text goes; the text itself is the backend's (_crb_text.h) when it is
   of one font and colour, else it is laid out by _CRTextLayout and drawn run by run */
#import <AppKit/NSAppKitCompat.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSGraphicsContext.h>
#import "_CRDrawing.h"
#import "_CRTextLayout.h"
#import "backend/_crb_text.h"
#import <math.h>

static CRTextLayoutRef _cr_create_text(CGContextRef cg, NSString *text, NSDictionary *attrs, CGFloat maxWidth) {
    NSFont *font = attrs ? [attrs objectForKey:NSFontAttributeName] : nil;
    NSString *fam = (font && font.fontName) ? font.fontName : _CRSystemFontFamily();
    NSParagraphStyle *ps = attrs ? [attrs objectForKey:NSParagraphStyleAttributeName] : nil;
    CRTextAlignment alignment = CRTextAlignmentLeft;
    if (ps && ps.alignment == NSTextAlignmentCenter) alignment = CRTextAlignmentCenter;
    else if (ps && ps.alignment == NSTextAlignmentRight) alignment = CRTextAlignmentRight;
    return _crb_text_create(cg, text, fam, font ? font.pointSize : 13.0, _CRFontTraits(font), alignment, maxWidth);
}

static void _cr_text_color(NSDictionary *attrs, CGFloat rgba[4]) {
    NSColor *color = (attrs ? [attrs objectForKey:NSForegroundColorAttributeName] : nil) ?: [NSColor labelColor];
    rgba[0] = color.redComponent;
    rgba[1] = color.greenComponent;
    rgba[2] = color.blueComponent;
    rgba[3] = color.alphaComponent;
}

/* --- The colours after the text --- */

/* As in AppKit, the text leaves its colour in the graphics context, for filling and for stroking: black when it has no
   colour attribute (whatever it is drawn with here). The rest of the graphics state is as before the text. A text which is
   empty or only line breaks changes nothing. */
static void _cr_leave_plain_color(NSString *text, NSDictionary *attrs) {
    NSUInteger length = text.length, i = 0;
    for (; i < length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c != '\n' && c != '\r' && c != 0x2028 && c != 0x2029 && c != 0x0085) break;
    }
    if (i == length) return;
    NSColor *color = [attrs objectForKey:NSForegroundColorAttributeName] ?: [NSColor blackColor];
    [color set];
}

/* The same for text of several runs: the colour of the last one of which something shows within the height. A run without a
   colour attribute makes only the fill colour black when one with a colour was drawn before it. */
static void _cr_leave_layout_colors(NSAttributedString *text, _CRTextLayout *layout, CGFloat height) {
    BOOL drawn = NO;
    NSColor *fill = nil, *stroke = nil;
    for (_CRTextLayoutLine *line in [layout.lines reverseObjectEnumerator]) {
        if (line.top >= height) continue;
        for (_CRTextLayoutRun *run in [line.runs reverseObjectEnumerator]) {
            if (run.isEllipsis) continue; /* (it has the colour of the text beside it) */
            stroke = [text attribute:NSForegroundColorAttributeName atIndex:run.range.location effectiveRange:NULL];
            if (!drawn) fill = stroke;
            drawn = YES;
            if (stroke) break;
        }
        if (stroke) break;
    }
    if (!drawn) return;
    [fill ?: [NSColor blackColor] setFill];
    [stroke ?: [NSColor blackColor] setStroke];
}

/* --- One font and colour: the text as a whole, by the backend --- */

static NSSize _cr_plain_size(NSString *self, NSDictionary *attrs) {
    CRTextLayoutRef layout = _cr_create_text(NULL, self, attrs, 0.0);
    NSSize size = _crb_text_size(layout);
    _crb_text_release(layout);
    return size;
}

static void _cr_plain_draw_at_point(NSString *self, NSPoint point, NSDictionary *attrs) {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;

    CRTextLayoutRef layout = _cr_create_text(cg, self, attrs, 0.0);
    CGFloat height = _crb_text_size(layout).height;

    CGFloat rgba[4];
    _cr_text_color(attrs, rgba);
    CGContextSaveGState(cg);
    if (CGContextIsFlipped(cg)) {
        CGContextTranslateCTM(cg, point.x, point.y);
    } else {
        /* Unflip Y locally so the text draws upright in AppKit bottom-left coordinates */
        CGContextTranslateCTM(cg, point.x, point.y + height);
        CGContextScaleCTM(cg, 1.0, -1.0);
    }
    _crb_text_draw(layout, cg, rgba);
    CGContextRestoreGState(cg);
    _crb_text_release(layout);
    _cr_leave_plain_color(self, attrs);
}

static void _cr_layout_draw_in_rect(NSAttributedString *self, NSRect rect);

/* How text which is too wide for a rectangle goes in it: as AppKit, by the paragraph style, whose default wraps at word
   boundaries */
static NSUInteger _cr_attributes_rect_mode(NSDictionary *attrs) {
    NSParagraphStyle *ps = attrs ? [attrs objectForKey:NSParagraphStyleAttributeName] : nil;
    return ps ? ps.lineBreakMode : NSLineBreakByWordWrapping;
}

/* How far below the top of a rectangle its only line of text starts. In AppKit it starts at the top, and so it does here
   when there is room to spare: a view which puts the text somewhere in a higher rectangle counts on that. Only in a row
   which is about as high as the text (18 points for a font of 13) the line is centred: the font here has a different line
   box from the macOS system font that the rows of the callers were made for. The limit goes by the size of the font, as
   the height of the line is not the same for all fonts. */
static CGFloat _cr_single_line_offset(CGFloat rectHeight, CGFloat lineHeight, CGFloat fontSize) {
    if (rectHeight <= lineHeight || rectHeight >= fontSize * 1.5) return 0.0;
    return floor((rectHeight - lineHeight) / 2.0);
}

static void _cr_plain_draw_in_rect(NSString *self, NSRect rect, NSDictionary *attrs) {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;
    /* the backend truncates the end of what is too wide; text which is wrapped, clipped or truncated elsewhere is laid
       out line by line (only when it does not fit: the text of one line looks the same either way) */
    if (_cr_attributes_rect_mode(attrs) != NSLineBreakByTruncatingTail && _cr_plain_size(self, attrs).width > rect.size.width) {
        _cr_layout_draw_in_rect([[NSAttributedString alloc] initWithString:self attributes:attrs], rect);
        return;
    }

    CRTextLayoutRef layout = _cr_create_text(cg, self, attrs, rect.size.width);
    CGFloat height = _crb_text_size(layout).height;

    CGFloat rgba[4];
    _cr_text_color(attrs, rgba);
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, NSRectToCGRect(rect));
    CGFloat dy = 0.0;
    if (_crb_text_line_count(layout) == 1) {
        NSFont *font = [attrs objectForKey:NSFontAttributeName];
        dy = _cr_single_line_offset(rect.size.height, height, font ? font.pointSize : 13.0);
    }
    if (CGContextIsFlipped(cg)) {
        CGContextTranslateCTM(cg, rect.origin.x, rect.origin.y + dy);
    } else {
        CGContextTranslateCTM(cg, rect.origin.x, rect.origin.y + rect.size.height - dy);
        CGContextScaleCTM(cg, 1.0, -1.0);
    }
    _crb_text_draw(layout, cg, rgba);
    CGContextRestoreGState(cg);
    _crb_text_release(layout);
    if (!NSIsEmptyRect(rect)) _cr_leave_plain_color(self, attrs);
}

/* --- Several runs, or the attributes which the backend does not draw: _CRTextLayout --- */

static BOOL _cr_number_set(id value) {
    return [value isKindOfClass:[NSNumber class]] && [value doubleValue] != 0.0;
}

static BOOL _cr_attributes_need_layout(NSDictionary *attrs) {
    return attrs && ([attrs objectForKey:NSBackgroundColorAttributeName] != nil ||
                     _cr_number_set([attrs objectForKey:NSUnderlineStyleAttributeName]) ||
                     _cr_number_set([attrs objectForKey:NSStrikethroughStyleAttributeName]) ||
                     _cr_number_set([attrs objectForKey:NSKernAttributeName]) ||
                     _cr_number_set([attrs objectForKey:NSObliquenessAttributeName]) ||
                     _cr_number_set([attrs objectForKey:NSBaselineOffsetAttributeName]));
}

/* One run, with attributes which the backend draws: it draws the text as a whole (as before) */
static BOOL _cr_attributed_is_plain(NSAttributedString *self) {
    if (self.length == 0) return !_cr_attributes_need_layout(self.attributes);
    NSRange range;
    NSDictionary *attrs = [self attributesAtIndex:0 effectiveRange:&range];
    return range.length >= self.length && !_cr_attributes_need_layout(attrs);
}

static NSParagraphStyle *_cr_first_paragraph_style(NSAttributedString *self) {
    return self.length ? [self attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] : nil;
}

static _CRTextLayout *_cr_make_layout(NSAttributedString *self, CGFloat width, NSUInteger mode) {
    return [[_CRTextLayout alloc] initWithAttributedString:self width:width lineBreakMode:mode maxLines:0];
}

/* As AppKit, the paragraph style says how the text goes in a rectangle; without one it is wrapped at word boundaries */
static NSUInteger _cr_rect_mode(NSAttributedString *self) {
    NSParagraphStyle *ps = _cr_first_paragraph_style(self);
    return ps ? ps.lineBreakMode : NSLineBreakByWordWrapping;
}

static void _cr_layout_draw_at_point(NSAttributedString *self, NSPoint point) {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;
    _CRTextLayout *layout = _cr_make_layout(self, 0.0, NSLineBreakByWordWrapping);
    CGContextSaveGState(cg);
    if (CGContextIsFlipped(cg)) {
        CGContextTranslateCTM(cg, point.x, point.y);
    } else {
        CGContextTranslateCTM(cg, point.x, point.y + layout.size.height);
        CGContextScaleCTM(cg, 1.0, -1.0);
    }
    [layout drawAtPoint:NSZeroPoint inContext:cg];
    CGContextRestoreGState(cg);
    _cr_leave_layout_colors(self, layout, INFINITY);
}

static void _cr_layout_draw_in_rect(NSAttributedString *self, NSRect rect) {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;
    _CRTextLayout *layout = _cr_make_layout(self, rect.size.width, _cr_rect_mode(self));
    CGFloat height = layout.size.height;
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, NSRectToCGRect(rect));
    CGFloat dy = 0.0;
    if (layout.lines.count == 1) {
        CGFloat fontSize = 0.0;
        for (_CRTextLayoutRun *run in layout.lines[0].runs) fontSize = MAX(fontSize, run.fontSize);
        dy = _cr_single_line_offset(rect.size.height, height, fontSize);
    }
    if (CGContextIsFlipped(cg)) {
        CGContextTranslateCTM(cg, rect.origin.x, rect.origin.y + dy);
    } else {
        CGContextTranslateCTM(cg, rect.origin.x, rect.origin.y + rect.size.height - dy);
        CGContextScaleCTM(cg, 1.0, -1.0);
    }
    [layout drawAtPoint:NSZeroPoint inContext:cg];
    CGContextRestoreGState(cg);
    /* AppKit clips a line which is cut off without an ellipsis, and takes back its colours with the clip */
    BOOL cut = _cr_rect_mode(self) == NSLineBreakByClipping && layout.size.width > rect.size.width;
    if (!cut && !NSIsEmptyRect(rect)) _cr_leave_layout_colors(self, layout, rect.size.height);
}

@implementation NSString (NSStringDrawing)

- (NSSize)sizeWithAttributes:(NSDictionary *)attrs {
    if (_cr_attributes_need_layout(attrs)) {
        return [[[NSAttributedString alloc] initWithString:self attributes:attrs] size];
    }
    return _cr_plain_size(self, attrs);
}

- (void)drawAtPoint:(NSPoint)point withAttributes:(NSDictionary *)attrs {
    if (_cr_attributes_need_layout(attrs)) {
        [[[NSAttributedString alloc] initWithString:self attributes:attrs] drawAtPoint:point];
        return;
    }
    _cr_plain_draw_at_point(self, point, attrs);
}

- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary *)attrs {
    if (_cr_attributes_need_layout(attrs)) {
        [[[NSAttributedString alloc] initWithString:self attributes:attrs] drawInRect:rect];
        return;
    }
    _cr_plain_draw_in_rect(self, rect, attrs);
}

- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options attributes:(NSDictionary *)attrs {
    return [[[NSAttributedString alloc] initWithString:self attributes:attrs] boundingRectWithSize:size options:options];
}

@end

@implementation NSAttributedString (NSAttributedStringDrawing)

- (NSSize)size {
    if (_cr_attributed_is_plain(self)) return _cr_plain_size(self.string, self.attributes);
    return _cr_make_layout(self, 0.0, NSLineBreakByWordWrapping).size;
}

- (void)drawAtPoint:(NSPoint)point {
    if (_cr_attributed_is_plain(self)) _cr_plain_draw_at_point(self.string, point, self.attributes);
    else _cr_layout_draw_at_point(self, point);
}

- (void)drawInRect:(NSRect)rect {
    if (_cr_attributed_is_plain(self)) _cr_plain_draw_in_rect(self.string, rect, self.attributes);
    else _cr_layout_draw_in_rect(self, rect);
}

- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options {
    BOOL lines = (options & NSStringDrawingUsesLineFragmentOrigin) != 0;
    CGFloat width = lines && size.width > 0 ? size.width : 0.0;
    NSParagraphStyle *ps = _cr_first_paragraph_style(self);
    NSUInteger mode = lines && ps ? ps.lineBreakMode : NSLineBreakByWordWrapping;
    NSSize used = _cr_make_layout(self, width, mode).size;
    return NSMakeRect(0, 0, used.width, used.height);
}

@end
