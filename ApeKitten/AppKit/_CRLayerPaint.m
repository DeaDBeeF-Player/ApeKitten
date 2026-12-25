/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Painting of the layer tree of a view, through CoreGraphics */
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSGraphicsContext.h>
#import <AppKit/NSImage.h>
#import <AppKit/NSAppKitCompat.h>
#import <AppKit/NSView.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "_CRDrawing.h"
#import "_CRTextLayout.h"
#import "backend/_crb_drawing.h"
#import "backend/_crb_text.h"
#import <math.h>
#import <stdio.h>
#import <stdlib.h>

extern BOOL _cr_layer_painting; /* QuartzCore.m: layer changes do not ask for another paint while painting */

/* The components of a layer's colour (an NSColor), its alpha multiplied by alpha */
static void _cr_layer_color(id color, double alpha, CGFloat rgba[4]) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [(NSColor *)color getRed:&r green:&g blue:&b alpha:&a];
    rgba[0] = r;
    rgba[1] = g;
    rgba[2] = b;
    rgba[3] = a * alpha;
}

/* Fills or strokes the current path with a layer's colour. A pattern begins at the corner of the layer which is the origin
   of its space (the bottom left one in a view which is not flipped, else the top left one), upright: `base` is the
   transform of that space. (measured with Core Animation) */
static void _cr_layer_paint_path(CGContextRef cg, BOOL stroke, id color, CGAffineTransform base, double alpha) {
    NSImage *pattern = _CRColorPattern(color);
    if (pattern) {
        BOOL flipped = CGContextIsFlipped(cg) != 0;
        _CRPaintPathWithPattern(cg, stroke, NO, color, base, flipped, flipped ? pattern.size.height : 0, alpha);
        return;
    }
    CGFloat rgba[4];
    _cr_layer_color(color, alpha, rgba);
    if (stroke) _crb_stroke_path(cg, rgba);
    else _crb_fill_path(cg, rgba);
}

void _CRContextAddRoundedRect(CGContextRef cg, CGFloat w, CGFloat h, CGFloat radius) {
    CGContextBeginPath(cg);
    if (radius <= 0.0) {
        CGContextAddRect(cg, CGRectMake(0, 0, w, h));
        return;
    }
    double r = radius;
    if (r > w / 2) r = w / 2;
    if (r > h / 2) r = h / 2;
    CGContextAddArc(cg, w - r, r, r, -M_PI / 2, 0, 0);
    CGContextAddArc(cg, w - r, h - r, r, 0, M_PI / 2, 0);
    CGContextAddArc(cg, r, h - r, r, M_PI / 2, M_PI, 0);
    CGContextAddArc(cg, r, r, r, M_PI, 3 * M_PI / 2, 0);
    CGContextClosePath(cg);
}

static CGRect _cr_contents_rect(double w, double h, double imgW, double imgH,
                                CALayerContentsGravity gravity, BOOL yUp) {
    if (!gravity || [gravity isEqualToString:kCAGravityResize]) {
        return CGRectMake(0, 0, w, h);
    }
    if ([gravity isEqualToString:kCAGravityResizeAspect]) {
        double s = fmin(w / imgW, h / imgH);
        double dw = imgW * s, dh = imgH * s;
        return CGRectMake((w - dw) * 0.5, (h - dh) * 0.5, dw, dh);
    }
    if ([gravity isEqualToString:kCAGravityResizeAspectFill]) {
        double s = fmax(w / imgW, h / imgH);
        double dw = imgW * s, dh = imgH * s;
        return CGRectMake((w - dw) * 0.5, (h - dh) * 0.5, dw, dh);
    }
    double x = (w - imgW) * 0.5;
    double y = (h - imgH) * 0.5;
    if ([gravity isEqualToString:kCAGravityLeft] ||
        [gravity isEqualToString:kCAGravityTopLeft] ||
        [gravity isEqualToString:kCAGravityBottomLeft]) {
        x = 0.0;
    } else if ([gravity isEqualToString:kCAGravityRight] ||
               [gravity isEqualToString:kCAGravityTopRight] ||
               [gravity isEqualToString:kCAGravityBottomRight]) {
        x = w - imgW;
    }
    if ([gravity isEqualToString:kCAGravityTop] ||
        [gravity isEqualToString:kCAGravityTopLeft] ||
        [gravity isEqualToString:kCAGravityTopRight]) {
        y = yUp ? (h - imgH) : 0.0;
    } else if ([gravity isEqualToString:kCAGravityBottom] ||
               [gravity isEqualToString:kCAGravityBottomLeft] ||
               [gravity isEqualToString:kCAGravityBottomRight]) {
        y = yUp ? 0.0 : (h - imgH);
    }
    return CGRectMake(x, y, imgW, imgH);
}

static NSString *const kTextLayerFamily = @"Helvetica";

/* The font of a text layer: its family and weight from `font` (an NSFont or a font name), its size from `fontSize`.
   A name may end in a style, as PostScript names do ("Courier-Bold"): the bold ones are bold, and the rest of the name
   is the family; the italic and oblique ones are italic. */
static NSFont *_cr_text_layer_font(CATextLayer *layer) {
    id object = (__bridge id)layer.font;
    NSString *family = kTextLayerFamily;
    BOOL bold = NO, italic = NO;
    CGFloat size = layer.fontSize > 0 ? layer.fontSize : 36.0;
    if ([object isKindOfClass:[NSFont class]]) {
        NSFont *font = object;
        family = font.fontName;
        bold = font.isBold;
        italic = font.isItalic;
    } else if ([object isKindOfClass:[NSString class]]) {
        family = object;
        NSArray<NSString *> *parts = [family componentsSeparatedByString:@"-"];
        NSString *style = parts.count > 1 ? [parts.lastObject lowercaseString] : @"";
        if ([style hasSuffix:@"mt"]) style = [style substringToIndex:style.length - 2];
        NSArray<NSString *> *boldStyles = @[ @"bold", @"semibold", @"demibold", @"extrabold", @"heavy", @"black",
                                             @"bolditalic", @"boldoblique" ];
        NSArray<NSString *> *otherStyles = @[ @"regular", @"roman", @"light", @"medium", @"italic", @"oblique" ];
        bold = [boldStyles containsObject:style];
        italic = [@[ @"italic", @"oblique", @"bolditalic", @"boldoblique" ] containsObject:style];
        if (bold || [otherStyles containsObject:style]) {
            family = [family substringToIndex:family.length - parts.lastObject.length - 1];
        }
    }
    return _CRFontWithFamilyTraits(family, size, (bold ? CRFontTraitBold : 0) | (italic ? CRFontTraitItalic : 0));
}

/* The text of a text layer with all of its attributes; nil without one */
static NSAttributedString *_cr_text_layer_string(CATextLayer *layer) {
    id string = layer.string;
    if ([string isKindOfClass:[NSString class]]) {
        return [[NSAttributedString alloc] initWithString:string attributes:@{
            NSFontAttributeName: _cr_text_layer_font(layer),
            NSForegroundColorAttributeName: (__bridge id)layer.foregroundColor ?: [NSColor blackColor] }];
    }
    if (![string isKindOfClass:[NSAttributedString class]]) return nil;
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithAttributedString:string];
    [string enumerateAttributesInRange:NSMakeRange(0, text.length)
                               options:0
                            usingBlock:^(NSDictionary<NSString *, id> *attrs, NSRange range, BOOL *stop) {
        (void)stop;
        if (!attrs[NSFontAttributeName]) {
            [text addAttribute:NSFontAttributeName value:_CRFontWithFamilyTraits(kTextLayerFamily, 12.0, 0) range:range];
        }
        if (!attrs[NSForegroundColorAttributeName]) {
            [text addAttribute:NSForegroundColorAttributeName value:[NSColor blackColor] range:range];
        }
    }];
    return text;
}

/* The text from the top of the layer, whose bounds are w x h, down */
static void _cr_paint_layer_text(CATextLayer *layer, CGContextRef cg, CGFloat w, CGFloat h) {
    NSAttributedString *text = _cr_text_layer_string(layer);
    if (text.length == 0) return;
    NSString *align = layer.alignmentMode, *cut = layer.truncationMode;
    NSTextAlignment alignment = [align isEqualToString:kCAAlignmentCenter]      ? NSTextAlignmentCenter
                                : [align isEqualToString:kCAAlignmentRight]     ? NSTextAlignmentRight
                                : [align isEqualToString:kCAAlignmentJustified] ? NSTextAlignmentJustified
                                                                                : NSTextAlignmentLeft;
    NSUInteger mode = [cut isEqualToString:kCATruncationStart]    ? NSLineBreakByTruncatingHead
                      : [cut isEqualToString:kCATruncationMiddle] ? NSLineBreakByTruncatingMiddle
                      : [cut isEqualToString:kCATruncationEnd]    ? NSLineBreakByTruncatingTail
                                                                  : NSLineBreakByClipping;
    _CRTextLayout *layout = [[_CRTextLayout alloc] initWithAttributedString:text size:NSMakeSize(w, h)
                                                                    wrapped:layer.wrapped cutMode:mode alignment:alignment];
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, CGRectMake(0, 0, w, h));
    if (!CGContextIsFlipped(cg)) {
        CGContextTranslateCTM(cg, 0, h);
        CGContextScaleCTM(cg, 1, -1);
    }
    [layout drawAtPoint:NSZeroPoint inContext:cg];
    CGContextRestoreGState(cg);
}

/* Whether the layer draws by itself, with drawInContext: or its delegate */
static BOOL _cr_layer_has_custom_drawing(CALayer *layer) {
    return [layer.delegate respondsToSelector:@selector(drawLayer:inContext:)] ||
           class_getMethodImplementation(object_getClass(layer), @selector(drawInContext:)) !=
           class_getMethodImplementation([CALayer class], @selector(drawInContext:));
}

/* Whether the layer is a single shape or picture, which can be painted with the opacity: nothing in it overlaps */
static BOOL _cr_layer_is_one_piece(CALayer *layer) {
    int pieces = [layer _backgroundColorObject] != nil;
    pieces += layer.contents != nil;
    pieces += [layer _borderColorObject] && layer.borderWidth > 0.0;
    if (layer.shadowOpacity > 0.0f) pieces++;
    return pieces < 2 && layer.sublayers.count == 0 && ![layer isKindOfClass:[CATextLayer class]] &&
           !_cr_layer_has_custom_drawing(layer);
}

/* The border of a layer of the size w x h at the origin of the context */
static void _cr_paint_layer_border(CALayer *layer, CGContextRef cg, double w, double h, double alpha) {
    id border = [layer _borderColorObject];
    double bw = layer.borderWidth;
    if (!border || !(bw > 0.0)) return;
    CGAffineTransform base = _crb_get_ctm(cg);
    CGContextSaveGState(cg);
    CGContextTranslateCTM(cg, bw / 2, bw / 2);
    _CRContextAddRoundedRect(cg, w - bw, h - bw, layer.cornerRadius > bw / 2 ? layer.cornerRadius - bw / 2 : 0);
    CGContextSetLineWidth(cg, bw);
    _cr_layer_paint_path(cg, YES, border, base, alpha);
    CGContextRestoreGState(cg);
}

static BOOL _cr_layer_has_shadow(CALayer *layer) {
    return layer.shadowOpacity > 0.0f && ([layer _backgroundColorObject] || layer.contents || layer.borderWidth > 0.0);
}

static double _cr_layer_blur(CALayer *layer) {
    return fmin(fmax(layer.shadowRadius, 0.0), 64.0);
}

/* The shadow of a layer of the size w x h at the origin of the context, blurred when shadowRadius > 0 */
static void _cr_paint_layer_shadow(CALayer *layer, CGContextRef cg, double w, double h, double alpha) {
    if (!_cr_layer_has_shadow(layer)) return;
    CGFloat rgba[4];
    double blur = _cr_layer_blur(layer);
    _cr_layer_color([layer _shadowColorObject] ?: [NSColor blackColor], alpha * layer.shadowOpacity, rgba);
    CGContextSaveGState(cg);
    CGContextTranslateCTM(cg, layer.shadowOffset.width, layer.shadowOffset.height);
    if (blur > 0.0) {
        _crb_fill_blurred_rounded_rect(cg, CGSizeMake(w, h), layer.cornerRadius, blur, rgba);
    } else {
        _CRContextAddRoundedRect(cg, w, h, layer.cornerRadius);
        _crb_fill_path(cg, rgba);
    }
    CGContextRestoreGState(cg);
}

/* Paints a layer and its sublayers with an opacity (that of the layer): shadow, background, contents, delegate
   drawLayer:inContext: / drawInContext:, text, what the view draws (content, for the root layer of a view), sublayers and
   border; without `edges` neither the shadow nor the border.
   A sublayer's frame is in its parent's coordinates; the space of the context is the layer tree's (y up for a view
   that is not flipped, set up by the caller). */
static void _cr_paint_layer(CALayer *layer, CGContextRef cg, CGRect rect, int depth, double alpha, BOOL edges,
                            void (^content)(void)) {
    if (!layer || layer.hidden || alpha <= 0.0 || depth > 32) return;
    double w = rect.size.width, h = rect.size.height;
    if (w <= 0 || h <= 0) return;
    if (alpha < 1.0 && (content || !_cr_layer_is_one_piece(layer))) {
        _crb_begin_group(cg);
        _cr_paint_layer(layer, cg, rect, depth, 1.0, edges, content);
        _crb_end_group(cg, alpha);
        return;
    }
    CGContextSaveGState(cg);
    CGContextTranslateCTM(cg, rect.origin.x, rect.origin.y);
    CGAffineTransform base = _crb_get_ctm(cg);
    id bg = [layer _backgroundColorObject];
    id contents = layer.contents;

    if (edges) _cr_paint_layer_shadow(layer, cg, w, h, alpha);
    if (bg) {
        _CRContextAddRoundedRect(cg, w, h, layer.cornerRadius);
        _cr_layer_paint_path(cg, NO, bg, base, alpha);
    }

    CGContextSaveGState(cg);
    if (layer.masksToBounds) {
        _CRContextAddRoundedRect(cg, w, h, layer.cornerRadius);
        CGContextClip(cg);
    }
    /* (what a view draws becomes the contents of its layer in AppKit, in place of those which the program set) */
    if (!content && [contents isKindOfClass:[NSImage class]]) {
        CGImageRef image = [(NSImage *)contents CGImageForProposedRect:NULL context:nil hints:nil];
        if (image) {
            double imgW = (double)CGImageGetWidth(image);
            double imgH = (double)CGImageGetHeight(image);
            if (imgW > 0.0 && imgH > 0.0) {
                BOOL yUp = !CGContextIsFlipped(cg);
                CGRect dst = _cr_contents_rect(w, h, imgW, imgH, layer.contentsGravity, yUp);
                if (dst.size.width > 0.0 && dst.size.height > 0.0) {
                    _crb_draw_image(cg, dst, image, alpha);
                }
            }
        }
    }
    if (_cr_layer_has_custom_drawing(layer)) {
        /* (the space of the layer as it is, which way ever y points) */
        BOOL flipped = CGContextIsFlipped(cg) != 0;
        _CRGraphicsContextPush(cg, (CGFloat)h, YES);
        _crb_set_flipped(cg, flipped);
        [layer drawInContext:cg];
        _CRGraphicsContextPop();
    }
    if ([layer isKindOfClass:[CATextLayer class]]) _cr_paint_layer_text((CATextLayer *)layer, cg, w, h);
    if (content) content();
    if (depth > 0 && [layer.delegate respondsToSelector:@selector(layoutSublayersOfLayer:)]) {
        [layer.delegate layoutSublayersOfLayer:layer];
    }
    for (CALayer *sub in layer.sublayers) {
        _cr_paint_layer(sub, cg, sub.frame, depth + 1, sub.opacity, YES, nil);
    }
    CGContextRestoreGState(cg);

    if (edges) _cr_paint_layer_border(layer, cg, w, h, alpha);
    CGContextRestoreGState(cg);
}

/* From the space of a view's peer, y down, to that of the view's layers; YES if that turns it. The caller saves the state. */
static BOOL _cr_enter_layer_space(NSView *view, CGContextRef cg, int h) {
    BOOL flipped = CGContextIsFlipped(cg) != 0, turned = ![view isFlipped];
    if (turned) {
        CGContextTranslateCTM(cg, 0, h);
        CGContextScaleCTM(cg, 1, -1);
    }
    _crb_set_flipped(cg, turned ? !flipped : flipped);
    return turned;
}

static void _cr_paint_view_layers(NSView *view, CALayer *root, CGContextRef cg, int w, int h, CGFloat opacity,
                                  BOOL edges, void (^content)(void));

void _CRViewPaintLayerTree(NSView *view, CALayer *root, CGContextRef cg, int w, int h) {
    _cr_paint_view_layers(view, root, cg, w, h, root.opacity, YES, nil);
}

void _CRViewPaintLayerTreeAndContent(NSView *view, CALayer *root, CGContextRef cg, int w, int h, CGFloat opacity,
                                     void (^content)(void)) {
    _cr_paint_view_layers(view, root, cg, w, h, opacity, YES, content);
}

void _CRViewPaintLayersUnderSubviews(NSView *view, CALayer *root, CGContextRef cg, int w, int h, void (^content)(void)) {
    _cr_paint_view_layers(view, root, cg, w, h, 1.0, NO, content);
}

void _CRViewPaintLayerBorder(NSView *view, CALayer *root, CGContextRef cg, int w, int h) {
    CGContextSaveGState(cg);
    _cr_enter_layer_space(view, cg, h);
    _cr_paint_layer_border(root, cg, w, h, 1.0);
    CGContextRestoreGState(cg);
}

CGRect _CRViewLayerShadowRect(NSView *view, CALayer *root, int w, int h) {
    if (!_cr_layer_has_shadow(root)) return CGRectZero;
    double blur = _cr_layer_blur(root), dx = root.shadowOffset.width, dy = root.shadowOffset.height;
    if (![view isFlipped]) dy = -dy;
    double pad = blur > 0.0 ? ceil(3.0 * blur) + 4.0 : 0.0; /* (as wide as the backends paint the blur, or wider) */
    double left = floor(dx - pad), top = floor(dy - pad);
    return CGRectMake(left, top, ceil(dx + w + pad) - left, ceil(dy + h + pad) - top);
}

void _CRViewPaintLayerShadow(NSView *view, CALayer *root, CGContextRef cg, int w, int h) {
    CGContextSaveGState(cg);
    _cr_enter_layer_space(view, cg, h);
    _cr_paint_layer_shadow(root, cg, w, h, 1.0);
    CGContextRestoreGState(cg);
}

static void _cr_paint_view_layers(NSView *view, CALayer *root, CGContextRef cg, int w, int h, CGFloat opacity,
                                  BOOL edges, void (^content)(void)) {
    if (getenv("APEKITTEN_DEBUG_LAYERS")) {
        fprintf(stderr, "layer paint %s %dx%d sublayers=%lu\n", class_getName(object_getClass(view)), w, h,
                (unsigned long)root.sublayers.count);
    }
    BOOL wasPainting = _cr_layer_painting;
    _cr_layer_painting = YES;
    /* the root layer is as big as its view, which layout code of the program reads */
    if ((int)root.bounds.size.width != w || (int)root.bounds.size.height != h) {
        root.frame = CGRectMake(0, 0, w, h);
        root.bounds = CGRectMake(0, 0, w, h);
    }
    CGRect shadow = _CRViewLayerShadowRect(view, root, w, h);
    view.needsLayout = NO;
    [view layout]; /* views set up their layers (colours, frames) here */
    id<CALayerDelegate> del = root.delegate;
    if ([del respondsToSelector:@selector(layoutSublayersOfLayer:)]) {
        [del layoutSublayersOfLayer:root];
    }
    CGRect now = _CRViewLayerShadowRect(view, root, w, h);
    if (!edges && !NSEqualRects(NSRectFromCGRect(shadow), NSRectFromCGRect(now))) {
        /* the shadow was painted before that (_CRViewPaintLayerShadow), and lies where this paint may not reach */
        __weak NSView *weak = view;
        dispatch_async(dispatch_get_main_queue(), ^{ weak.needsDisplay = YES; });
    }
    CGContextSaveGState(cg);
    BOOL flipped = CGContextIsFlipped(cg) != 0, turned = _cr_enter_layer_space(view, cg, h);
    /* the view draws in the space the context came with */
    void (^drawing)(void) = !content ? nil : ^{
        _cr_layer_painting = wasPainting;
        CGContextSaveGState(cg);
        if (turned) {
            CGContextTranslateCTM(cg, 0, h);
            CGContextScaleCTM(cg, 1, -1);
        }
        _crb_set_flipped(cg, flipped);
        content();
        CGContextRestoreGState(cg);
        _cr_layer_painting = YES;
    };
    _cr_paint_layer(root, cg, CGRectMake(0, 0, w, h), 0, opacity, edges, drawing);
    CGContextRestoreGState(cg);
    _cr_layer_painting = wasPainting;
}
