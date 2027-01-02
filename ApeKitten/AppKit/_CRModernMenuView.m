/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The drawing of the menus which ApeKitten draws itself: see _CRModernMenuView.h */

#import "_CRModernMenuView.h"
#import "_CRModernMenuMetrics.h"
#import "_CRAnimation.h"
#import "_CRDrawing.h"
#import "_CRImage.h"
#import "backend/_crb_drawing.h"
#import "backend/_crb_image.h"
#import "backend/_crb_text.h"
#import <QuartzCore/CAAnimation.h>
#import <math.h>
#import <string.h>

/* --- Colours and pixels --- */

static void _cr_mm_rgba(uint32_t argb, CGFloat rgba[4]) {
    rgba[0] = ((argb >> 16) & 255) / 255.0;
    rgba[1] = ((argb >> 8) & 255) / 255.0;
    rgba[2] = (argb & 255) / 255.0;
    rgba[3] = (argb >> 24) / 255.0;
}

static uint32_t _cr_mm_argb_of(NSColor *color) {
    CGFloat r = 0.0, g = 0.0, b = 0.0, a = 1.0;
    [color getRed:&r green:&g blue:&b alpha:&a];
    return (uint32_t)lround(a * 255.0) << 24 | (uint32_t)lround(r * 255.0) << 16 | (uint32_t)lround(g * 255.0) << 8 |
           (uint32_t)lround(b * 255.0);
}

static double _cr_mm_scale(CGContextRef c) {
    double scale = _crb_context_pixel_scale(c);
    return scale > 0.0 ? scale : 1.0;
}

static double _cr_mm_snap(double v, double scale) {
    return floor(v * scale + 0.5) / scale;
}

/* The edges on whole pixels: at a scale of 1.5 too, everything which isn't round is sharp */
static NSRect _cr_mm_snap_rect(NSRect r, double scale) {
    double x0 = _cr_mm_snap(NSMinX(r), scale), y0 = _cr_mm_snap(NSMinY(r), scale);
    double x1 = _cr_mm_snap(NSMaxX(r), scale), y1 = _cr_mm_snap(NSMaxY(r), scale);
    return NSMakeRect(x0, y0, x1 - x0, y1 - y0);
}

/* A line of this many points has whole pixels, and at least one */
static double _cr_mm_line(double points, double scale) {
    return fmax(floor(points * scale + 0.5), 1.0) / scale;
}

/* The smallest rectangle on whole pixels which holds this one: clipping there cuts no pixel in two */
static NSRect _cr_mm_outer_rect(NSRect r, double scale) {
    double x0 = floor(NSMinX(r) * scale + 1e-6) / scale, y0 = floor(NSMinY(r) * scale + 1e-6) / scale;
    double x1 = ceil(NSMaxX(r) * scale - 1e-6) / scale, y1 = ceil(NSMaxY(r) * scale - 1e-6) / scale;
    return NSMakeRect(x0, y0, fmax(x1 - x0, 0.0), fmax(y1 - y0, 0.0));
}

/* --- Shapes --- */

static void _cr_mm_add_rounded(CGContextRef c, NSRect r, double radius) {
    double x0 = NSMinX(r), y0 = NSMinY(r), x1 = NSMaxX(r), y1 = NSMaxY(r);
    radius = fmin(radius, fmin(x1 - x0, y1 - y0) / 2);
    if (radius <= 0.0) {
        CGContextAddRect(c, CGRectMake(x0, y0, x1 - x0, y1 - y0));
        return;
    }
    const double k = radius * (1.0 - 0.5522847498); /* a quarter of a circle as a curve */
    CGContextMoveToPoint(c, x0 + radius, y0);
    CGContextAddLineToPoint(c, x1 - radius, y0);
    CGContextAddCurveToPoint(c, x1 - k, y0, x1, y0 + k, x1, y0 + radius);
    CGContextAddLineToPoint(c, x1, y1 - radius);
    CGContextAddCurveToPoint(c, x1, y1 - k, x1 - k, y1, x1 - radius, y1);
    CGContextAddLineToPoint(c, x0 + radius, y1);
    CGContextAddCurveToPoint(c, x0 + k, y1, x0, y1 - k, x0, y1 - radius);
    CGContextAddLineToPoint(c, x0, y0 + radius);
    CGContextAddCurveToPoint(c, x0, y0 + k, x0 + k, y0, x0 + radius, y0);
    CGContextClosePath(c);
}

static void _cr_mm_set_fill(CGContextRef c, uint32_t argb) {
    CGFloat rgba[4];
    _cr_mm_rgba(argb, rgba);
    CGContextSetRGBFillColor(c, rgba[0], rgba[1], rgba[2], rgba[3]);
}

static void _cr_mm_fill(CGContextRef c, NSRect r, double radius, uint32_t argb) {
    if (r.size.width <= 0.0 || r.size.height <= 0.0) return;
    _cr_mm_set_fill(c, argb);
    CGContextBeginPath(c);
    _cr_mm_add_rounded(c, r, radius);
    CGContextFillPath(c);
}

/* The frame between a rounded rectangle and the one which is smaller by `line` on each side */
static void _cr_mm_fill_frame(CGContextRef c, NSRect r, double radius, double line, uint32_t argb) {
    if (r.size.width <= 2 * line || r.size.height <= 2 * line) return;
    _cr_mm_set_fill(c, argb);
    CGContextBeginPath(c);
    _cr_mm_add_rounded(c, r, radius);
    _cr_mm_add_rounded(c, NSInsetRect(r, line, line), radius - line);
    CGContextEOFillPath(c);
}

static void _cr_mm_focus_frame(CGContextRef c, NSRect r, double scale, const _CRModernMenuColors *colors) {
    double outer = _cr_mm_line(CR_MM_FOCUS_OUTER, scale), inner = _cr_mm_line(CR_MM_FOCUS_INNER, scale);
    _cr_mm_fill_frame(c, r, CR_MM_FOCUS_RADIUS, outer, colors->focusOuter);
    _cr_mm_fill_frame(c, NSInsetRect(r, outer, outer), CR_MM_FOCUS_RADIUS - outer, inner, colors->focusInner);
}

/* A line through the points of a glyph, whose square begins at (x, y); part: the size of the square as a part of that which
   the points are for. The line doesn't get thinner. Its outline is filled, with round ends for each piece: Windows would draw
   a line which is up to 1.5 pixels wide with one pixel. */
static void _cr_mm_glyph(CGContextRef c, const double (*points)[2], size_t count, double x, double y, double part,
                         uint32_t argb) {
    double radius = CR_MM_GLYPH_LINE * fmax(part, 1.0) / 2;
    _cr_mm_set_fill(c, argb);
    CGContextBeginPath(c);
    for (size_t i = 1; i < count; i++) {
        double x0 = x + points[i - 1][0] * part, y0 = y + points[i - 1][1] * part;
        double x1 = x + points[i][0] * part, y1 = y + points[i][1] * part;
        double side = atan2(y1 - y0, x1 - x0) + M_PI_2;
        CGContextMoveToPoint(c, x0 + radius * cos(side), y0 + radius * sin(side));
        CGContextAddArc(c, x0, y0, radius, side, side + M_PI, 0);
        CGContextAddArc(c, x1, y1, radius, side - M_PI, side, 0);
        CGContextClosePath(c);
    }
    CGContextFillPath(c);
}

/* --- Text --- */

/* The baseline, on a whole pixel, of a line of text whose middle is at centerY */
static double _cr_mm_baseline(double centerY, double fontSize, double scale) {
    return _cr_mm_snap(centerY + CR_MM_BASELINE_DOWN * fontSize, scale);
}

/* The width as it is drawn, which at a scale of 2 may differ a bit from what the layout measured */
static double _cr_mm_drawn_width(CGContextRef c, NSString *text, double fontSize, CRFontTraits traits) {
    const char *utf8 = text.UTF8String;
    if (!utf8) return 0.0;
    return _crb_text_measure_drawn_run(c, _CRModernMenuFontFamily(), fontSize, traits, utf8, strlen(utf8));
}

/* A text of one line from x on, cut at `end` */
static void _cr_mm_text(CGContextRef c, NSString *text, double x, double end, double centerY, double fontSize,
                        CRFontTraits traits, double scale, uint32_t argb) {
    const char *utf8 = text.UTF8String;
    if (!utf8 || !*utf8 || end <= x) return;
    CGFloat rgba[4];
    _cr_mm_rgba(argb, rgba);
    double baseline = _cr_mm_baseline(centerY, fontSize, scale);
    /* (the widths of the layout are rounded up, so a text which fits is not cut) */
    BOOL cut = x + _CRModernMenuStyledTextWidth(text, fontSize, traits) > end + 0.01;
    if (cut) {
        CGContextSaveGState(c);
        CGContextClipToRect(c, NSRectToCGRect(_cr_mm_snap_rect(NSMakeRect(x - 1, baseline - 2 * fontSize, end - x + 1,
                                                                          3 * fontSize), scale)));
    }
    _crb_text_draw_run(c, _cr_mm_snap(x, scale), baseline, _CRModernMenuFontFamily(), fontSize, traits, rgba, utf8,
                       strlen(utf8));
    if (cut) CGContextRestoreGState(c);
}

/* Is it a text from right to left? Its first letter says so. */
static BOOL _cr_mm_reads_left(NSString *text) {
    NSCharacterSet *letters = [NSCharacterSet letterCharacterSet];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if ((c >= 0x0590 && c <= 0x08FF) || (c >= 0xFB1D && c <= 0xFDFF) || (c >= 0xFE70 && c <= 0xFEFC)) return YES;
        if ([letters characterIsMember:c]) return NO;
    }
    return NO;
}

/* The same between `left` and `right`, and ending at the right: in a menu which is read from right to left. One which doesn't
   fit is cut at its end: at the left if it is a text from right to left. */
static void _cr_mm_text_before(CGContextRef c, NSString *text, double left, double right, double centerY, double fontSize,
                               CRFontTraits traits, double scale, uint32_t argb) {
    if (text.length == 0 || right <= left) return;
    BOOL readsLeft = _cr_mm_reads_left(text);
    if (!readsLeft && _CRModernMenuStyledTextWidth(text, fontSize, traits) > right - left + 0.01) {
        _cr_mm_text(c, text, left, right, centerY, fontSize, traits, scale, argb);
        return;
    }
    /* (Windows would take the text as one from left to right, and put a full stop at its end to the right of it) */
    if (readsLeft) text = [NSString stringWithFormat:@"\u202B%@\u202C", text];
    double width = _cr_mm_drawn_width(c, text, fontSize, traits), x = floor((right - width) * scale) / scale;
    CGContextSaveGState(c);
    if (x < left) {
        CGContextClipToRect(c, NSRectToCGRect(_cr_mm_snap_rect(NSMakeRect(left, centerY - 2 * fontSize, right - left + 1,
                                                                          4 * fontSize), scale)));
    }
    _cr_mm_text(c, text, x, INFINITY, centerY, fontSize, traits, scale, argb);
    CGContextRestoreGState(c);
}

/* The text of a search result, with its bold parts. The layout has made it fit. toLeft: it ends at x. */
static void _cr_mm_result(CGContextRef c, _CRModernMenuRow *row, double x, BOOL toLeft, double centerY, double scale,
                          uint32_t argb) {
    CGFloat color[4];
    _cr_mm_rgba(argb, color);
    const CGFloat *rgba = color;
    double baseline = _cr_mm_baseline(centerY, CR_MM_TITLE_FONT_SIZE, scale);
    if (toLeft) {
        __block double width = 0.0;
        _CRModernMenuEachRun(row.shownText, row.shownBoldRanges, ^(NSString *run, BOOL isBold) {
            const char *utf8 = run.UTF8String;
            if (!utf8) return;
            width += _crb_text_measure_drawn_run(c, _CRModernMenuFontFamily(), CR_MM_TITLE_FONT_SIZE,
                                                 isBold ? CRFontTraitBold : CRFontTraitsRegular, utf8, strlen(utf8));
        });
        x -= width;
    }
    __block double at = _cr_mm_snap(x, scale);
    _CRModernMenuEachRun(row.shownText, row.shownBoldRanges, ^(NSString *run, BOOL isBold) {
        const char *utf8 = run.UTF8String;
        if (!utf8) return;
        CRFontTraits traits = isBold ? CRFontTraitBold : CRFontTraitsRegular;
        size_t length = strlen(utf8);
        _crb_text_draw_run(c, at, baseline, _CRModernMenuFontFamily(), CR_MM_TITLE_FONT_SIZE, traits, rgba, utf8, length);
        at += _crb_text_measure_drawn_run(c, _CRModernMenuFontFamily(), CR_MM_TITLE_FONT_SIZE, traits, utf8, length);
    });
}

/* --- The shadow ---
   Blurring is slow, and during the animation the shadow has another height in every frame. So it is made once, as a picture
   with the pixels of the screen, for a menu of this width which is only as high as it needs to be: in the middle of the
   picture all rows of pixels are the same. The upper and the lower end are drawn from it, and the middle again and again. */

#define CR_MM_SHADOW_MIDDLE 64 /* pixels which are the same */
#define CR_MM_SHADOW_CACHE 4   /* a menu and its open submenus */

typedef struct {
    int width, height; /* of the menu in pixels, height of the one in the picture */
    int level;
    BOOL dark;
    double scale;
} CRShadowKey;

typedef struct {
    CRShadowKey key;
    CGImageRef image;
} CRShadowPicture;

static BOOL _cr_mm_same_shadow(CRShadowKey a, CRShadowKey b) {
    return a.width == b.width && a.height == b.height && a.level == b.level && a.dark == b.dark && a.scale == b.scale;
}

/* How far it reaches from the menu, in pixels */
typedef struct {
    int left, top, right, bottom;
} CRPixelInsets;

static CRPixelInsets _cr_mm_shadow_insets(NSInteger level, double scale) {
    NSEdgeInsets e = _CRModernMenuInsets(_CRModernMenuStyleShadow, level);
    CRPixelInsets p = { (int)ceil(e.left * scale), (int)ceil(e.top * scale), (int)ceil(e.right * scale),
                        (int)ceil(e.bottom * scale) };
    return p;
}

static void _cr_mm_shadow_layer(CGContextRef c, CRShadowKey key, double blur, double down, double opacity) {
    const CGFloat black[4] = { 0.0, 0.0, 0.0, opacity };
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, 0.0, floor(down * key.scale + 0.5));
    _crb_fill_blurred_rounded_rect(c, CGSizeMake(key.width, key.height), CR_MM_MENU_RADIUS * key.scale,
                                   blur * CR_MM_SHADOW_SIGMA * key.scale, black);
    CGContextRestoreGState(c);
}

static CGImageRef _cr_mm_make_shadow(CRShadowKey key) {
    CRPixelInsets insets = _cr_mm_shadow_insets(key.level, key.scale);
    CGContextRef c = CGBitmapContextCreateARGB32((size_t)(key.width + insets.left + insets.right),
                                                 (size_t)(key.height + insets.top + insets.bottom));
    if (!c) return NULL;
    CGContextTranslateCTM(c, insets.left, insets.top);
    const _CRModernMenuColors *colors = _CRModernMenuColorsFor(key.dark);
    double e = fmin((CR_MM_SHADOW_Z + CR_MM_SHADOW_Z_LEVEL * key.level) / 2, CR_MM_SHADOW_E_MAX);
    if (e > CR_MM_SHADOW_E_TWO_LAYERS) {
        _cr_mm_shadow_layer(c, key, e, e * CR_MM_SHADOW_DOWN, colors->shadowOpacityFirst);
        _cr_mm_shadow_layer(c, key, e * CR_MM_SHADOW_2_BLUR, CR_MM_SHADOW_2_DOWN, colors->shadowOpacitySecond);
    } else {
        _cr_mm_shadow_layer(c, key, e, e * CR_MM_SHADOW_DOWN, colors->shadowOpacity);
    }
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return image;
}

/* The picture, which the cache keeps */
static CGImageRef _cr_mm_shadow_picture(CRShadowKey key) {
    static CRShadowPicture cache[CR_MM_SHADOW_CACHE];
    static int next;
    for (int i = 0; i < CR_MM_SHADOW_CACHE; i++) {
        if (cache[i].image && _cr_mm_same_shadow(cache[i].key, key)) return cache[i].image;
    }
    CGImageRef image = _cr_mm_make_shadow(key);
    if (!image) return NULL;
    if (cache[next].image) CGImageRelease(cache[next].image);
    cache[next].key = key;
    cache[next].image = image;
    next = (next + 1) % CR_MM_SHADOW_CACHE;
    return image;
}

/* The shadow of the menu at `frame`, which is on whole pixels */
static void _cr_mm_draw_shadow(CGContextRef c, NSRect frame, NSInteger level, BOOL dark, double scale) {
    int width = (int)lround(frame.size.width * scale), height = (int)lround(frame.size.height * scale);
    if (width <= 0 || height <= 0) return;
    CRPixelInsets insets = _cr_mm_shadow_insets(level, scale);
    /* the picture from its top to where all rows are the same, and from there to the bottom */
    int end = insets.bottom + (int)ceil(CR_MM_MENU_RADIUS * scale);
    CRShadowKey key = { width, height, (int)level, dark, scale };
    BOOL repeats = height > 2 * end + CR_MM_SHADOW_MIDDLE;
    if (repeats) key.height = 2 * end + CR_MM_SHADOW_MIDDLE;
    CGImageRef image = _cr_mm_shadow_picture(key);
    if (!image) return;

    double w = width + insets.left + insets.right, h = key.height + insets.top + insets.bottom;
    double x = NSMinX(frame) - insets.left / scale;
    double y = NSMinY(frame) * scale - insets.top; /* (pixels from here on) */
    CGContextSaveGState(c);
    CGContextSetInterpolationQuality(c, kCGInterpolationNone);
    int total = height + insets.top + insets.bottom;
    int upper = insets.top + end, lower = end + insets.bottom;
    for (int at = 0; at < total;) {
        int from = at, rows = total; /* in the picture */
        if (repeats) {
            if (at < upper) {
                rows = upper - at;
            } else if (at < total - lower) {
                from = upper;
                rows = (int)fmin(CR_MM_SHADOW_MIDDLE, total - lower - at);
            } else {
                from = (int)h - (total - at);
            }
        }
        CGContextSaveGState(c);
        CGContextClipToRect(c, CGRectMake(x, (y + at) / scale, w / scale, rows / scale));
        _crb_draw_image(c, CGRectMake(x, (y + at - from) / scale, w / scale, h / scale), image, 1.0);
        CGContextRestoreGState(c);
        at += rows;
    }
    CGContextRestoreGState(c);
}

/* --- Icons --- */

static void _cr_mm_draw_icon(CGContextRef c, NSImage *image, NSRect square, uint32_t argb, double scale) {
    NSSize size = image.size;
    if (size.width <= 0.0 || size.height <= 0.0) return;
    double factor = fmin(square.size.width / size.width, square.size.height / size.height);
    size = NSMakeSize(size.width * factor, size.height * factor);
    NSRect rect = _cr_mm_snap_rect(NSMakeRect(NSMidX(square) - size.width / 2, NSMidY(square) - size.height / 2, size.width,
                                              size.height), scale);
    int width = (int)lround(rect.size.width * scale), height = (int)lround(rect.size.height * scale);
    if (width < 1 || height < 1) return;
    CGImageRef picture = [image _copySurfaceForPixelWidth:width height:height tint:nil];
    if (!picture) return;
    double opacity = 1.0; /* (as on macOS: colours of its own are not dimmed in a disabled row) */
    if (image.isTemplate) {
        /* the form in the colour of the text */
        CGFloat rgba[4];
        _cr_mm_rgba(argb, rgba);
        CGImageRef tinted = _CRImageCreateCopy(picture);
        CGImageRelease(picture);
        if (!tinted) return;
        _CRImageTint(tinted, [NSColor colorWithRed:rgba[0] green:rgba[1] blue:rgba[2] alpha:1.0]);
        picture = tinted;
        opacity = rgba[3];
    }
    _crb_draw_image(c, NSRectToCGRect(rect), picture, opacity);
    CGImageRelease(picture);
}

/* --- A menu --- */

/* Around the view of a row: as large as the part of the row which shows, and cuts off the rest. The view itself isn't
   hidden or taken out while the menu opens or scrolls, so that a field in it keeps the focus. */
@interface _CRModernMenuRowClip : NSView
@property (nonatomic, strong) NSView *content;
@end

@implementation _CRModernMenuRowClip
- (BOOL)isFlipped { return YES; }
@end

@implementation _CRModernMenuView {
    _CRModernMenuLayout *_menuLayout;
    NSInteger _level;
    BOOL _dark, _pressed, _opensUpwards;
    BOOL _drawn, _opens; /* _opens: from the next drawing on */
    NSInteger _highlightedRow, _openRow, _focusedRow, _inactiveRow;
    NSArray<NSString *> *_accessKeys;
    CGFloat _scrollOffset, _visibleHeight;
    NSMutableArray<_CRModernMenuRowClip *> *_clips; /* one for each row with a view */
}

- (instancetype)initWithMenuLayout:(_CRModernMenuLayout *)layout level:(NSInteger)level {
    NSEdgeInsets insets = _CRModernMenuInsets(layout.style, level);
    self = [super initWithFrame:NSMakeRect(0.0, 0.0, layout.size.width + insets.left + insets.right,
                                           layout.size.height + insets.top + insets.bottom)];
    if (!self) return nil;
    _level = level > 0 ? level : 0;
    [self setMenuLayout:layout];
    return self;
}

- (BOOL)isFlipped { return YES; }

- (_CRModernMenuLayout *)menuLayout { return _menuLayout; }
- (NSInteger)level { return _level; }
- (NSEdgeInsets)insets { return _CRModernMenuInsets(_menuLayout.style, _level); }

- (void)setMenuLayout:(_CRModernMenuLayout *)layout {
    if (layout == _menuLayout) return;
    _opens = NO;
    self.visibleHeight = 0.0;
    _menuLayout = layout;
    _highlightedRow = _openRow = _focusedRow = _inactiveRow = -1;
    _accessKeys = nil;
    _scrollOffset = 0.0;
    NSEdgeInsets insets = self.insets;
    NSSize size = NSMakeSize(layout.size.width + insets.left + insets.right, layout.size.height + insets.top + insets.bottom);
    if (!NSEqualSizes(size, self.frame.size)) [self setFrameSize:size];
    [self rowsChanged];
}

- (void)rowsChanged {
    /* (a view which is in both stays where it is: a search field keeps the focus) */
    NSMutableArray<_CRModernMenuRowClip *> *clips = [NSMutableArray array];
    for (_CRModernMenuRow *row in _menuLayout.rows) {
        if (!row.view) continue;
        _CRModernMenuRowClip *clip = nil;
        for (_CRModernMenuRowClip *old in _clips) {
            if (old.content == row.view) clip = old;
        }
        if (!clip) {
            clip = [[_CRModernMenuRowClip alloc] initWithFrame:NSZeroRect];
            clip.clipsToBounds = YES;
            clip.content = row.view;
            [clip addSubview:row.view];
        }
        [clips addObject:clip];
    }
    for (_CRModernMenuRowClip *old in _clips) {
        if ([clips containsObject:old]) continue;
        [old removeFromSuperview];
        if (old.content.superview == old) [old.content removeFromSuperview];
    }
    _clips = clips;
    for (_CRModernMenuRowClip *clip in _clips) {
        if (clip.superview != self) [self addSubview:clip];
    }
    [self _placeViews];
    [self setNeedsDisplay:YES];
}

- (void)giveViewsBack {
    /* (one may be in another menu by now) */
    for (_CRModernMenuRowClip *clip in _clips) {
        if (clip.content.superview == clip) [clip.content removeFromSuperview];
    }
}

/* --- Where things are --- */

- (NSRect)menuRect {
    NSEdgeInsets insets = self.insets;
    return NSMakeRect(insets.left, insets.top, _menuLayout.size.width, _menuLayout.size.height);
}

- (CGFloat)_missingHeight {
    CGFloat height = _menuLayout.size.height;
    return _visibleHeight > 0.0 && _visibleHeight < height ? height - _visibleHeight : 0.0;
}

/* The border as it is now */
- (NSRect)_visibleMenuRect {
    NSRect menu = self.menuRect;
    if (_menuLayout.style != _CRModernMenuStyleShadow) return menu; /* (no pixel of its window may be left out) */
    CGFloat missing = [self _missingHeight];
    menu.size.height -= missing;
    if (_opensUpwards) menu.origin.y += missing;
    return menu;
}

/* What moves with the content: from the coordinates of the menu to those of the view */
- (NSPoint)_contentOrigin {
    NSRect menu = self.menuRect;
    CGFloat missing = [self _missingHeight];
    return NSMakePoint(menu.origin.x, menu.origin.y + (_opensUpwards ? missing : -missing) - _scrollOffset);
}

- (NSRect)rectOfRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_menuLayout.rows.count) return NSZeroRect;
    NSPoint origin = [self _contentOrigin];
    return NSOffsetRect(_menuLayout.rows[(NSUInteger)row].frame, origin.x, origin.y);
}

- (NSRect)openRectOfRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_menuLayout.rows.count) return NSZeroRect;
    NSRect menu = self.menuRect;
    return NSOffsetRect(_menuLayout.rows[(NSUInteger)row].frame, menu.origin.x, menu.origin.y - _scrollOffset);
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    if (!NSPointInRect(point, [self _visibleMenuRect])) return -1;
    NSPoint origin = [self _contentOrigin];
    return [_menuLayout rowAtPoint:NSMakePoint(point.x - origin.x, point.y - origin.y - _scrollOffset)
                      scrollOffset:_scrollOffset];
}

- (void)_placeViews {
    CGFloat border = _CRModernMenuBorder(_menuLayout.style);
    NSRect shown = NSInsetRect([self _visibleMenuRect], border, border + CR_MM_MENU_PADDING);
    NSUInteger next = 0;
    NSInteger index = 0;
    for (_CRModernMenuRow *row in _menuLayout.rows) {
        if (row.view) {
            _CRModernMenuRowClip *clip = _clips[next++];
            NSRect rect = [self rectOfRow:index];
            double top = fmin(fmax(NSMinY(rect), NSMinY(shown)), NSMaxY(shown));
            double bottom = fmin(fmax(NSMaxY(rect), top), fmax(NSMaxY(shown), top));
            clip.frame = NSMakeRect(NSMinX(rect), top, rect.size.width, bottom - top);
            NSRect frame = NSOffsetRect(row.viewFrame, 0.0, NSMinY(rect) - top);
            if (_menuLayout.rightToLeft) frame.origin.x = rect.size.width - NSMaxX(frame);
            row.view.frame = frame;
        }
        index++;
    }
}

/* --- State --- */

/* Everything which a highlight changes is inside of it. So the corners of the menu, where the shadow shines through, are only
   drawn again for the focus frame, which goes to the edge of the row. */
- (void)_invalidateRow:(NSInteger)row {
    NSRect rect = [self rectOfRow:row];
    if (rect.size.height <= 0.0) return;
    _CRModernMenuRow *shown = _menuLayout.rows[(NSUInteger)row];
    if (shown.hasItemView) {
        [shown.view setNeedsDisplay:YES]; /* (it may draw a highlight) */
        return;
    }
    if (row != _focusedRow) rect = NSInsetRect(rect, CR_MM_HIGHLIGHT_MARGIN_X, CR_MM_HIGHLIGHT_MARGIN_Y);
    [self setNeedsDisplayInRect:rect];
}

- (BOOL)_isSelectable:(NSInteger)row { return row >= 0 && _menuLayout.rows[(NSUInteger)row].selectable; }

/* The row of an open submenu only as long as the pointer and the keyboard are on no other row of this menu: then the submenu
   closes in a moment. (Where a search result is shown it leads to the result, and stays.) */
- (BOOL)_isLit:(NSInteger)row {
    if (![self _isSelectable:row]) return NO;
    if (row == _highlightedRow || row == _focusedRow) return YES;
    return row == _openRow && (row == _inactiveRow || (![self _isSelectable:_highlightedRow] && ![self _isSelectable:_focusedRow]));
}

- (void)_change:(NSInteger *)slot to:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_menuLayout.rows.count) row = -1;
    NSInteger before = *slot;
    if (row == before) return;
    BOOL openLit = [self _isLit:_openRow];
    [self _invalidateRow:before];
    *slot = row;
    [self _invalidateRow:row];
    if (_openRow != before && _openRow != row && [self _isLit:_openRow] != openLit) [self _invalidateRow:_openRow];
}

- (NSInteger)highlightedRow { return _highlightedRow; }
- (void)setHighlightedRow:(NSInteger)row { [self _change:&_highlightedRow to:row]; }
- (NSInteger)openRow { return _openRow; }
- (void)setOpenRow:(NSInteger)row { [self _change:&_openRow to:row]; }
- (NSInteger)focusedRow { return _focusedRow; }
- (void)setFocusedRow:(NSInteger)row { [self _change:&_focusedRow to:row]; }
- (NSInteger)inactiveRow { return _inactiveRow; }
- (void)setInactiveRow:(NSInteger)row { [self _change:&_inactiveRow to:row]; }

- (BOOL)pressed { return _pressed; }
- (void)setPressed:(BOOL)pressed {
    if (pressed == _pressed) return;
    _pressed = pressed;
    [self _invalidateRow:_highlightedRow];
}

- (BOOL)dark { return _dark; }
- (void)setDark:(BOOL)dark {
    if (dark == _dark) return;
    _dark = dark;
    [self setNeedsDisplay:YES];
}

- (NSArray<NSString *> *)accessKeys { return _accessKeys; }
- (void)setAccessKeys:(NSArray<NSString *> *)keys {
    if (keys == _accessKeys || [keys isEqualToArray:_accessKeys]) return;
    _accessKeys = [keys copy];
    [self setNeedsDisplay:YES];
}

- (CGFloat)scrollOffset { return _scrollOffset; }
- (void)setScrollOffset:(CGFloat)offset {
    offset = [_menuLayout clampedScrollOffset:offset];
    if (offset == _scrollOffset) return;
    _scrollOffset = offset;
    [self _placeViews];
    [self setNeedsDisplay:YES];
}

- (CGFloat)visibleHeight { return _visibleHeight > 0.0 ? _visibleHeight : _menuLayout.size.height; }
- (void)setVisibleHeight:(CGFloat)height {
    CGFloat before = [self _missingHeight];
    _visibleHeight = height;
    if ([self _missingHeight] != before) {
        [self _placeViews];
        [self setNeedsDisplay:YES];
    }
    _CRAnimationValueWasSet(self, @"visibleHeight");
}

+ (id)defaultAnimationForKey:(NSAnimatablePropertyKey)key {
    return [key isEqualToString:@"visibleHeight"] ? [CABasicAnimation animation] : [super defaultAnimationForKey:key];
}

- (void)openFromHeight:(CGFloat)height {
    if (_drawn) return;
    self.visibleHeight = height;
    _opens = YES;
}

- (void)stopOpening {
    _opens = NO;
    _CRAnimationStop(self, @"visibleHeight");
}

- (void)_beginOpening {
    _opens = NO;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = CR_MM_OPEN_MS / 1000.0;
        context.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.0f :0.0f :0.0f :1.0f];
        self.animator.visibleHeight = _menuLayout.size.height;
    }];
}

- (BOOL)opensUpwards { return _opensUpwards; }
- (void)setOpensUpwards:(BOOL)upwards {
    if (upwards == _opensUpwards) return;
    _opensUpwards = upwards;
    if ([self _missingHeight] <= 0.0) return;
    [self _placeViews];
    [self setNeedsDisplay:YES];
}

/* --- Drawing --- */

- (void)drawRect:(NSRect)dirtyRect {
    CGContextRef c = [NSGraphicsContext currentContext].CGContext;
    if (c) [self drawInContext:c dirtyRect:dirtyRect];
    _drawn = YES;
    if (_opens) [self _beginOpening];
}

- (void)drawInContext:(CGContextRef)c dirtyRect:(NSRect)dirtyRect {
    double scale = _cr_mm_scale(c);
    const _CRModernMenuColors *colors = _CRModernMenuColorsFor(_dark);
    BOOL plain = _menuLayout.style != _CRModernMenuStyleShadow;
    dirtyRect = _cr_mm_outer_rect(dirtyRect, scale);
    CGContextSaveGState(c);
    CGContextClipToRect(c, NSRectToCGRect(dirtyRect));

    NSRect frame = _cr_mm_snap_rect([self _visibleMenuRect], scale);
    double border = _cr_mm_line(_CRModernMenuBorder(_menuLayout.style), scale);
    double radius = plain ? 0.0 : CR_MM_MENU_RADIUS;
    if (plain) {
        /* (to the last pixel of the view, also where its size isn't whole pixels) */
        frame = NSUnionRect(frame, _cr_mm_outer_rect(self.bounds, scale));
        _cr_mm_fill(c, frame, 0.0, colors->plainBorder);
    } else {
        /* the colour fringes of LCD smoothing need an opaque window */
        CGContextSetShouldSmoothFonts(c, false);
        if (!NSContainsRect(NSInsetRect(frame, border, radius), dirtyRect)) {
            _cr_mm_draw_shadow(c, frame, _level, _dark, scale);
        }
    }
    NSRect inside = NSInsetRect(frame, border, border);
    _cr_mm_fill(c, inside, radius - border, colors->menuBackground);
    /* the border lies on the shadow, as in WinUI: the background ends where it begins */
    if (!plain) _cr_mm_fill_frame(c, frame, radius, border, colors->border);

    CGContextSaveGState(c);
    BOOL moved = [self _missingHeight] > 0.0;
    NSRect window = inside;
    if (_menuLayout.maximumScrollOffset > 0.0) {
        window = NSInsetRect(window, 0.0, CR_MM_MENU_PADDING);
        CGContextClipToRect(c, NSRectToCGRect(_cr_mm_snap_rect(window, scale)));
    } else if (moved && !plain) {
        CGContextBeginPath(c);
        _cr_mm_add_rounded(c, inside, radius - border);
        CGContextClip(c);
    } else {
        CGContextClipToRect(c, NSRectToCGRect(inside));
    }
    NSRect needed = NSIntersectionRect(dirtyRect, window);
    for (NSInteger i = 0; i < (NSInteger)_menuLayout.rows.count; i++) {
        if (!NSIsEmptyRect(NSIntersectionRect([self rectOfRow:i], needed))) [self _drawRow:i inContext:c scale:scale colors:colors];
    }
    CGContextRestoreGState(c);

    NSRect bar = [_menuLayout scrollBarAtOffset:_scrollOffset];
    if (bar.size.height > 0.0 && !moved) {
        bar = _cr_mm_snap_rect(NSOffsetRect(bar, self.insets.left, self.insets.top), scale);
        _cr_mm_fill(c, bar, bar.size.width / 2, colors->scrollBar);
    }
    if (_accessKeys && !moved) [self _drawAccessKeysInContext:c scale:scale colors:colors];
    CGContextRestoreGState(c);
}

- (void)_drawRow:(NSInteger)index inContext:(CGContextRef)c scale:(double)scale colors:(const _CRModernMenuColors *)colors {
    _CRModernMenuRow *row = _menuLayout.rows[(NSUInteger)index];
    NSRect rect = [self rectOfRow:index];
    if (row.kind == _CRModernMenuRowView) return;
    if (row.kind == _CRModernMenuRowSeparator) {
        double line = _cr_mm_line(CR_MM_SEPARATOR_HEIGHT, scale);
        double y = _cr_mm_snap(NSMinY(rect) + CR_MM_SEPARATOR_MARGIN, scale);
        _cr_mm_fill(c, NSMakeRect(NSMinX(rect), y, rect.size.width, line), 0.0, colors->separator);
        return;
    }

    NSPoint origin = [self _contentOrigin];
    NSRect highlight = NSOffsetRect([_menuLayout highlightOfRow:index], origin.x, origin.y);
    /* (one chosen by the keyboard looks as one with the pointer) */
    BOOL lit = [self _isLit:index];
    if (lit && !row.enabled && colors->disabledFrame) {
        _cr_mm_fill_frame(c, _cr_mm_snap_rect(highlight, scale), CR_MM_HIGHLIGHT_RADIUS,
                          _cr_mm_line(CR_MM_MENU_BORDER_CONTRAST, scale), colors->disabledFrame);
    } else if (lit) {
        /* (the text of a disabled one could not be read on the accent colour) */
        uint32_t fill = !row.enabled ? colors->highlight
                        : colors->rowHighlight ? colors->rowHighlight
                        : index == _inactiveRow ? _cr_mm_argb_of([NSColor unemphasizedSelectedContentBackgroundColor])
                                                : _cr_mm_argb_of([NSColor selectedContentBackgroundColor]);
        _cr_mm_fill(c, _cr_mm_snap_rect(highlight, scale), CR_MM_HIGHLIGHT_RADIUS, fill);
    }
    uint32_t chosen = !lit ? 0
                      : colors->rowHighlightText ? colors->rowHighlightText
                      : index == _inactiveRow ? _cr_mm_argb_of([NSColor unemphasizedSelectedTextColor])
                                              : _cr_mm_argb_of([NSColor alternateSelectedControlTextColor]);
    uint32_t text = !row.enabled ? colors->disabled : lit ? chosen : colors->text;
    uint32_t secondary = !row.enabled ? colors->disabled : lit ? chosen : colors->secondary;
    uint32_t symbol = !row.enabled ? colors->disabled : lit ? chosen : colors->symbol;
    double factor = _menuLayout.factor;
    double top = NSMinY(highlight) + CR_MM_ROW_PADDING_TOP * factor;
    double bottom = NSMaxY(highlight) - CR_MM_ROW_PADDING_BOTTOM * factor;
    double middle = (top + bottom) / 2;

    if (row.state != NSControlStateValueOff) {
        static const double check[][2] = CR_MM_CHECK_POINTS;
        static const double mixed[][2] = CR_MM_MIXED_POINTS;
        BOOL on = row.state == NSControlStateValueOn;
        double size = [_menuLayout scaled:CR_MM_CHECK_SIZE];
        /* (a check mark is not turned) */
        double x = NSMinX([_menuLayout mirrored:NSMakeRect(_menuLayout.checkX, 0.0, size, 0.0)]);
        _cr_mm_glyph(c, on ? check : mixed, on ? sizeof(check) / sizeof(check[0]) : sizeof(mixed) / sizeof(mixed[0]),
                     origin.x + x, _cr_mm_snap(middle - size / 2, scale), size / CR_MM_CHECK_SIZE, lit ? text : symbol);
    }
    if (row.image) {
        double size = [_menuLayout scaled:CR_MM_ICON_SIZE];
        NSRect square = [_menuLayout mirrored:NSMakeRect(_menuLayout.iconX, middle - size / 2, size, size)];
        _cr_mm_draw_icon(c, row.image, NSOffsetRect(square, origin.x, 0.0), text, scale);
    }

    BOOL mirrored = _menuLayout.rightToLeft;
    double titleX = _menuLayout.titleX, titleEnd = [_menuLayout titleEndOfRow:index];
    NSRect title = [_menuLayout mirrored:NSMakeRect(titleX, 0.0, titleEnd - titleX, 0.0)];
    double x = origin.x + NSMinX(title), end = origin.x + NSMaxX(title);
    if (row.shownText && !(mirrored && _cr_mm_reads_left(row.shownText))) {
        _cr_mm_result(c, row, mirrored ? end : x, mirrored, middle, scale, text);
    } else {
        void (*draw)(CGContextRef, NSString *, double, double, double, double, CRFontTraits, double, uint32_t) =
            mirrored ? _cr_mm_text_before : _cr_mm_text;
        draw(c, row.shownText ?: row.title, x, end, middle, CR_MM_TITLE_FONT_SIZE * factor, CRFontTraitsRegular, scale, text);
        if (row.path) {
            double used = ceil(_CRModernMenuTextWidth(row.title, CR_MM_TITLE_FONT_SIZE * factor) - 0.01) +
                          [_menuLayout scaled:CR_MM_PATH_GAP];
            draw(c, row.path, mirrored ? x : x + used, mirrored ? end - used : end, middle, CR_MM_SHORTCUT_FONT_SIZE * factor,
                 CRFontTraitsRegular, scale, secondary);
        }
    }
    double trailing = origin.x + (mirrored ? _menuLayout.size.width - _menuLayout.trailingX : _menuLayout.trailingX);
    if (row.hasSubmenu) {
        double arrow[][2] = CR_MM_ARROW_POINTS;
        const size_t count = sizeof(arrow) / sizeof(arrow[0]);
        for (size_t i = 0; mirrored && i < count; i++) arrow[i][0] = CR_MM_ARROW_SIZE - arrow[i][0];
        double size = [_menuLayout scaled:CR_MM_ARROW_SIZE];
        _cr_mm_glyph(c, (const double (*)[2])arrow, count, mirrored ? trailing : trailing - size,
                     _cr_mm_snap(middle + CR_MM_ARROW_DOWN * factor - size / 2, scale), size / CR_MM_ARROW_SIZE, symbol);
    } else if (row.shortcut) {
        double width = CR_MM_SHORTCUT_ALIGN_RIGHT ? _cr_mm_drawn_width(c, row.shortcut, CR_MM_SHORTCUT_FONT_SIZE * factor,
                                                                       CRFontTraitsRegular)
                                                  : _menuLayout.shortcutWidth;
        /* they end at the edge, on both sides */
        double start = mirrored ? trailing : trailing - width;
        _cr_mm_text(c, row.shortcut, start, start + width + 1.0, (top + CR_MM_SHORTCUT_DOWN * factor + bottom) / 2,
                    CR_MM_SHORTCUT_FONT_SIZE * factor, CRFontTraitsRegular, scale, secondary);
    }
}

- (void)_drawAccessKeysInContext:(CGContextRef)c scale:(double)scale colors:(const _CRModernMenuColors *)colors {
    BOOL plain = _menuLayout.style != _CRModernMenuStyleShadow;
    NSRect menu = self.menuRect;
    NSRect shown = NSOffsetRect(_menuLayout.visibleRowsRect, menu.origin.x, menu.origin.y);
    double fontSize = CR_MM_KEY_FONT_SIZE * _menuLayout.factor, height = [_menuLayout scaled:CR_MM_KEY_HEIGHT];
    for (NSUInteger i = 0; i < _accessKeys.count && i < _menuLayout.rows.count; i++) {
        NSString *key = _accessKeys[i];
        NSRect row = [self rectOfRow:(NSInteger)i];
        if (key.length == 0 || NSMidY(row) < NSMinY(shown) || NSMidY(row) > NSMaxY(shown)) continue;
        double text = ceil(_CRModernMenuTextWidth(key, fontSize) - 0.01);
        double width = plain ? [_menuLayout scaled:CR_MM_KEY_PLAIN_WIDTH]
                             : ceil(text + 2 * CR_MM_KEY_PADDING * _menuLayout.factor);
        double x = plain ? _CRModernMenuBorder(_menuLayout.style) : CR_MM_KEY_OVERLAP - width;
        x = fmax(menu.origin.x + x, 0.0);
        if (_menuLayout.rightToLeft) x = self.bounds.size.width - x - width; /* (the margins at both sides are the same) */
        NSRect label = _cr_mm_snap_rect(NSMakeRect(x, NSMidY(row) - height / 2, width, height), scale);
        _cr_mm_fill(c, label, 0.0, colors->keyBackground);
        _cr_mm_text(c, key, NSMidX(label) - _cr_mm_drawn_width(c, key, fontSize, CRFontTraitsRegular) / 2,
                    NSMaxX(label) + 1.0, NSMidY(label), fontSize, CRFontTraitsRegular, scale, colors->keyText);
    }
}
@end

/* --- The menu bar --- */

@implementation _CRModernMenuBarView {
    _CRModernMenuBarLayout *_barLayout;
    BOOL _dark, _drawsBackground, _pressed;
    NSInteger _highlightedItem, _openItem, _resultItem, _focusedItem;
    NSArray<NSString *> *_accessKeys;
}

- (instancetype)initWithBarLayout:(_CRModernMenuBarLayout *)layout {
    self = [super initWithFrame:NSMakeRect(0.0, 0.0, layout.size.width, layout.size.height)];
    if (!self) return nil;
    _barLayout = layout;
    _drawsBackground = YES;
    _highlightedItem = _openItem = _resultItem = _focusedItem = -1;
    return self;
}

- (BOOL)isFlipped { return YES; }

- (_CRModernMenuBarLayout *)barLayout { return _barLayout; }
- (void)setBarLayout:(_CRModernMenuBarLayout *)layout {
    if (layout == _barLayout) return;
    BOOL same = layout.items.count == _barLayout.items.count;
    for (NSUInteger i = 0; same && i < layout.items.count; i++) {
        same = layout.items[i].item == _barLayout.items[i].item;
    }
    _barLayout = layout;
    if (!same) {
        _highlightedItem = _openItem = _resultItem = _focusedItem = -1;
        _accessKeys = nil;
    }
    [self setNeedsDisplay:YES];
}

- (void)_invalidateItem:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_barLayout.items.count) return;
    [self setNeedsDisplayInRect:NSInsetRect(_barLayout.items[(NSUInteger)index].frame, -CR_MM_BAR_FOCUS_OUTSET, 0.0)];
}

- (void)_change:(NSInteger *)slot to:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_barLayout.items.count) index = -1;
    NSInteger before = *slot;
    if (index == before) return;
    *slot = index;
    [self _invalidateItem:before];
    [self _invalidateItem:index];
}

- (NSInteger)highlightedItem { return _highlightedItem; }
- (void)setHighlightedItem:(NSInteger)index { [self _change:&_highlightedItem to:index]; }
- (NSInteger)openItem { return _openItem; }
- (void)setOpenItem:(NSInteger)index { [self _change:&_openItem to:index]; }
- (NSInteger)resultItem { return _resultItem; }
- (void)setResultItem:(NSInteger)index { [self _change:&_resultItem to:index]; }
- (NSInteger)focusedItem { return _focusedItem; }
- (void)setFocusedItem:(NSInteger)index { [self _change:&_focusedItem to:index]; }

- (BOOL)pressed { return _pressed; }
- (void)setPressed:(BOOL)pressed {
    if (pressed == _pressed) return;
    _pressed = pressed;
    [self _invalidateItem:_highlightedItem];
}

- (BOOL)dark { return _dark; }
- (void)setDark:(BOOL)dark {
    if (dark == _dark) return;
    _dark = dark;
    [self setNeedsDisplay:YES];
}

- (BOOL)drawsBackground { return _drawsBackground; }
- (void)setDrawsBackground:(BOOL)draws {
    if (draws == _drawsBackground) return;
    _drawsBackground = draws;
    [self setNeedsDisplay:YES];
}

- (NSArray<NSString *> *)accessKeys { return _accessKeys; }
- (void)setAccessKeys:(NSArray<NSString *> *)keys {
    if (keys == _accessKeys || [keys isEqualToArray:_accessKeys]) return;
    _accessKeys = [keys copy];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    CGContextRef c = [NSGraphicsContext currentContext].CGContext;
    if (c) [self drawInContext:c dirtyRect:dirtyRect];
}

- (void)drawInContext:(CGContextRef)c dirtyRect:(NSRect)dirtyRect {
    double scale = _cr_mm_scale(c);
    const _CRModernMenuColors *colors = _CRModernMenuColorsFor(_dark);
    dirtyRect = _cr_mm_outer_rect(dirtyRect, scale);
    CGContextSaveGState(c);
    CGContextClipToRect(c, NSRectToCGRect(dirtyRect));
    if (_drawsBackground) _cr_mm_fill(c, dirtyRect, 0.0, colors->barBackground);
    NSInteger index = 0;
    for (_CRModernMenuBarItem *item in _barLayout.items) {
        if (!NSIsEmptyRect(NSIntersectionRect(NSInsetRect(item.frame, -CR_MM_BAR_FOCUS_OUTSET, 0.0), dirtyRect))) {
            [self _drawItem:item index:index inContext:c scale:scale colors:colors];
        }
        index++;
    }
    CGContextRestoreGState(c);
}

- (void)_drawItem:(_CRModernMenuBarItem *)item index:(NSInteger)index inContext:(CGContextRef)c scale:(double)scale
           colors:(const _CRModernMenuColors *)colors {
    NSRect rect = _cr_mm_snap_rect(item.frame, scale);
    uint32_t highlight = 0;
    if (item.enabled) {
        BOOL open = index == _openItem || index == _resultItem;
        if (index == _highlightedItem) highlight = _pressed && !open ? colors->pressed : colors->highlight;
        else if (open) highlight = colors->openBarItem;
    }
    if (highlight) _cr_mm_fill(c, rect, CR_MM_BAR_ITEM_RADIUS, highlight);
    uint32_t text = !item.enabled ? colors->disabled : highlight ? colors->highlightText : colors->text;
    double middle = NSMidY(item.frame);
    if (!item.item) {
        for (int i = -1; i <= 1; i++) {
            NSRect dot = NSMakeRect(NSMidX(item.frame) + i * CR_MM_BAR_DOT_DISTANCE - CR_MM_BAR_DOT_SIZE / 2,
                                    middle - CR_MM_BAR_DOT_SIZE / 2, CR_MM_BAR_DOT_SIZE, CR_MM_BAR_DOT_SIZE);
            _cr_mm_fill(c, dot, CR_MM_BAR_DOT_SIZE / 2, text);
        }
    } else {
        double x = NSMinX(item.frame) + CR_MM_BAR_ITEM_PADDING, fontSize = _CRModernMenuBarFontSize();
        CRFontTraits traits = (CRFontTraits)_CRModernMenuBarFontTraits();
        BOOL readsLeft = _barLayout.rightToLeft && _cr_mm_reads_left(item.title);
        if (readsLeft) {
            _cr_mm_text_before(c, item.title, NSMinX(item.frame), NSMaxX(item.frame) - CR_MM_BAR_ITEM_PADDING, middle,
                               fontSize, traits, scale, text);
        } else {
            _cr_mm_text(c, item.title, x, NSMaxX(item.frame), middle, fontSize, traits, scale, text);
        }
        NSString *key = index < (NSInteger)_accessKeys.count ? _accessKeys[(NSUInteger)index] : nil;
        NSRange range = key.length > 0 ? [item.title rangeOfString:key options:NSCaseInsensitiveSearch]
                                       : NSMakeRange(NSNotFound, 0);
        if (range.location != NSNotFound) {
            double from = _cr_mm_drawn_width(c, [item.title substringToIndex:range.location], fontSize, traits);
            double to = _cr_mm_drawn_width(c, [item.title substringToIndex:NSMaxRange(range)], fontSize, traits);
            double y = _cr_mm_baseline(middle, fontSize, scale) + CR_MM_KEY_UNDERLINE_DOWN;
            double start = readsLeft ? NSMaxX(item.frame) - CR_MM_BAR_ITEM_PADDING - to : x + from;
            NSRect line = _cr_mm_snap_rect(NSMakeRect(start, y, to - from, 0.0), scale);
            line.size.height = _cr_mm_line(CR_MM_KEY_UNDERLINE, scale);
            _cr_mm_fill(c, line, 0.0, text);
        }
    }
    if (index == _focusedItem) {
        NSRect frame = NSInsetRect(item.frame, -CR_MM_BAR_FOCUS_OUTSET, 0.0);
        _cr_mm_focus_frame(c, _cr_mm_snap_rect(frame, scale), scale, colors);
    }
}
@end
