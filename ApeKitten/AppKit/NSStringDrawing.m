/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Drawing of strings: the attributes and where the text goes; the text itself is the backend's (_crb_text.h) */
#import <AppKit/NSAppKitCompat.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSGraphicsContext.h>
#import "_CRDrawing.h"
#import "backend/_crb_text.h"
#import <math.h>

NSString *const NSBaselineOffsetAttributeName = @"NSBaselineOffset";

static CRTextLayoutRef _cr_create_text(CGContextRef cg, NSString *text, NSDictionary *attrs, CGFloat maxWidth) {
    NSFont *font = attrs ? [attrs objectForKey:NSFontAttributeName] : nil;
    NSString *fam = (font && font.fontName) ? font.fontName : _CRSystemFontFamily();
    NSParagraphStyle *ps = attrs ? [attrs objectForKey:NSParagraphStyleAttributeName] : nil;
    CRTextAlignment alignment = CRTextAlignmentLeft;
    if (ps && ps.alignment == NSTextAlignmentCenter) alignment = CRTextAlignmentCenter;
    else if (ps && ps.alignment == NSTextAlignmentRight) alignment = CRTextAlignmentRight;
    return _crb_text_create(cg, text, fam, font ? font.pointSize : 13.0, font && font.isBold, alignment, maxWidth);
}

static void _cr_text_color(NSDictionary *attrs, CGFloat rgba[4]) {
    NSColor *color = (attrs ? [attrs objectForKey:NSForegroundColorAttributeName] : nil) ?: [NSColor labelColor];
    rgba[0] = color.redComponent;
    rgba[1] = color.greenComponent;
    rgba[2] = color.blueComponent;
    rgba[3] = color.alphaComponent;
}

@implementation NSString (NSStringDrawing)

- (NSSize)sizeWithAttributes:(NSDictionary *)attrs {
    CRTextLayoutRef layout = _cr_create_text(NULL, self, attrs, 0.0);
    NSSize size = _crb_text_size(layout);
    _crb_text_release(layout);
    return size;
}

- (void)drawAtPoint:(NSPoint)point withAttributes:(NSDictionary *)attrs {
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
}

- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary *)attrs {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;

    CRTextLayoutRef layout = _cr_create_text(cg, self, attrs, rect.size.width);
    CGFloat height = _crb_text_size(layout).height;

    CGFloat rgba[4];
    _cr_text_color(attrs, rgba);
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, NSRectToCGRect(rect));
    /* A single line in a rectangle about one line tall (a table row, a label) is centred vertically: the font
       here has a different line box from the macOS system font that the callers' row heights were made for */
    CGFloat dy = 0.0;
    if (_crb_text_line_count(layout) == 1 && rect.size.height > height && rect.size.height < height * 2.0) {
        dy = floor((rect.size.height - height) / 2.0);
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
}

@end

@implementation NSAttributedString (NSAttributedStringDrawing)

- (NSSize)size {
    return [self.string sizeWithAttributes:self.attributes];
}

- (void)drawAtPoint:(NSPoint)point {
    [self.string drawAtPoint:point withAttributes:self.attributes];
}

- (void)drawInRect:(NSRect)rect {
    [self.string drawInRect:rect withAttributes:self.attributes];
}

@end
