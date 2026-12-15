#import <AppKit/NSGraphicsContext.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSBezierPath.h>
#import <cairo.h>
#import <pango/pangocairo.h>
#import <math.h>
#import <stdlib.h>

typedef struct {
    double r, g, b, a;
} _CRColorRGBA;

typedef struct {
    _CRColorRGBA fill;
    _CRColorRGBA stroke;
} _CRGraphicsState;

#define CR_MAX_GSTATE_DEPTH 64
#define CR_MAX_CONTEXT_DEPTH 16

@interface NSGraphicsContext () {
@public
    cairo_t *_cr;
    _CRGraphicsState _stateStack[CR_MAX_GSTATE_DEPTH];
    int _stateTop;
}
@end

static NSGraphicsContext *g_contextStack[CR_MAX_CONTEXT_DEPTH];
static int g_contextDepth = 0;

/* Internal C entry points called by NSView draw handler */
void _CRGraphicsContextPushCairo(void *cairoCtx, CGFloat height) {
    if (g_contextDepth >= CR_MAX_CONTEXT_DEPTH || !cairoCtx) {
        return;
    }
    cairo_t *cr = (cairo_t *)cairoCtx;
    cairo_save(cr);
    /* Flip Y axis so (0, 0) is bottom-left like macOS AppKit */
    cairo_translate(cr, 0.0, (double)height);
    cairo_scale(cr, 1.0, -1.0);

    NSGraphicsContext *ctx = [[NSGraphicsContext alloc] init];
    ctx->_cr = cr;
    ctx->_stateTop = 0;
    ctx->_stateStack[0].fill = (_CRColorRGBA){ 0.0, 0.0, 0.0, 1.0 };
    ctx->_stateStack[0].stroke = (_CRColorRGBA){ 0.0, 0.0, 0.0, 1.0 };

    g_contextStack[g_contextDepth++] = ctx;
}

void _CRGraphicsContextPop(void) {
    if (g_contextDepth <= 0) {
        return;
    }
    NSGraphicsContext *ctx = g_contextStack[--g_contextDepth];
    g_contextStack[g_contextDepth] = nil;
    if (ctx && ctx->_cr) {
        cairo_restore(ctx->_cr);
        ctx->_cr = NULL;
    }
}

@implementation NSGraphicsContext

+ (NSGraphicsContext *)currentContext {
    if (g_contextDepth <= 0) {
        return nil;
    }
    return g_contextStack[g_contextDepth - 1];
}

- (CGContextRef)CGContext {
    return (CGContextRef)_cr;
}

- (void)saveGraphicsState {
    if (_cr) {
        cairo_save(_cr);
    }
    if (_stateTop + 1 < CR_MAX_GSTATE_DEPTH) {
        _stateStack[_stateTop + 1] = _stateStack[_stateTop];
        _stateTop++;
    }
}

- (void)restoreGraphicsState {
    if (_stateTop > 0) {
        _stateTop--;
    }
    if (_cr) {
        cairo_restore(_cr);
    }
}

@end

@implementation NSColor {
    CGFloat _r, _g, _b, _a;
}

+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    NSColor *c = [[self alloc] init];
    if (c) {
        c->_r = red;
        c->_g = green;
        c->_b = blue;
        c->_a = alpha;
    }
    return c;
}

+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha {
    return [self colorWithRed:white green:white blue:white alpha:alpha];
}

+ (NSColor *)blackColor { return [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:1.0]; }
+ (NSColor *)whiteColor { return [self colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0]; }
+ (NSColor *)clearColor { return [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0]; }
+ (NSColor *)grayColor { return [self colorWithRed:0.5 green:0.5 blue:0.5 alpha:1.0]; }
+ (NSColor *)lightGrayColor { return [self colorWithRed:0.67 green:0.67 blue:0.67 alpha:1.0]; }
+ (NSColor *)darkGrayColor { return [self colorWithRed:0.33 green:0.33 blue:0.33 alpha:1.0]; }
+ (NSColor *)redColor { return [self colorWithRed:1.0 green:0.0 blue:0.0 alpha:1.0]; }
+ (NSColor *)greenColor { return [self colorWithRed:0.0 green:1.0 blue:0.0 alpha:1.0]; }
+ (NSColor *)blueColor { return [self colorWithRed:0.0 green:0.0 blue:1.0 alpha:1.0]; }

+ (NSColor *)labelColor { return [self colorWithRed:0.12 green:0.12 blue:0.12 alpha:1.0]; }
+ (NSColor *)secondaryLabelColor { return [self colorWithRed:0.45 green:0.45 blue:0.45 alpha:1.0]; }
+ (NSColor *)controlBackgroundColor { return [self colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0]; }
+ (NSColor *)windowBackgroundColor { return [self colorWithRed:0.95 green:0.95 blue:0.95 alpha:1.0]; }
+ (NSColor *)selectedContentBackgroundColor { return [self colorWithRed:0.21 green:0.52 blue:0.89 alpha:1.0]; }
+ (NSColor *)separatorColor { return [self colorWithRed:0.82 green:0.82 blue:0.82 alpha:1.0]; }
+ (NSColor *)controlTextColor { return [self labelColor]; }
+ (NSColor *)alternateSelectedControlTextColor { return [self whiteColor]; }

- (CGColorRef)CGColor {
    return (__bridge CGColorRef)self;
}

- (CGFloat)redComponent { return _r; }
- (CGFloat)greenComponent { return _g; }
- (CGFloat)blueComponent { return _b; }
- (CGFloat)alphaComponent { return _a; }

- (void)setFill {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (ctx) {
        ctx->_stateStack[ctx->_stateTop].fill = (_CRColorRGBA){ _r, _g, _b, _a };
    }
}

- (void)setStroke {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (ctx) {
        ctx->_stateStack[ctx->_stateTop].stroke = (_CRColorRGBA){ _r, _g, _b, _a };
    }
}

- (void)set {
    [self setFill];
    [self setStroke];
}

@end

typedef enum {
    _CRPathOpMoveTo = 0,
    _CRPathOpLineTo = 1
} _CRPathOpType;

typedef struct {
    _CRPathOpType type;
    double x;
    double y;
} _CRPathOp;

@implementation NSBezierPath {
    _CRPathOp *_ops;
    size_t _count;
    size_t _capacity;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lineWidth = 1.0;
    }
    return self;
}

- (void)dealloc {
    free(_ops);
}

+ (NSBezierPath *)bezierPath {
    return [[self alloc] init];
}

+ (NSBezierPath *)bezierPathWithRect:(NSRect)rect {
    NSBezierPath *p = [self bezierPath];
    [p moveToPoint:NSMakePoint(rect.origin.x, rect.origin.y)];
    [p lineToPoint:NSMakePoint(rect.origin.x + rect.size.width, rect.origin.y)];
    [p lineToPoint:NSMakePoint(rect.origin.x + rect.size.width, rect.origin.y + rect.size.height)];
    [p lineToPoint:NSMakePoint(rect.origin.x, rect.origin.y + rect.size.height)];
    [p lineToPoint:NSMakePoint(rect.origin.x, rect.origin.y)];
    return p;
}

+ (NSBezierPath *)bezierPathWithOvalInRect:(NSRect)rect {
    NSBezierPath *p = [self bezierPath];
    double cx = rect.origin.x + rect.size.width * 0.5;
    double cy = rect.origin.y + rect.size.height * 0.5;
    double rx = rect.size.width * 0.5;
    double ry = rect.size.height * 0.5;
    const int segs = 32;
    for (int i = 0; i <= segs; i++) {
        double a = (2.0 * 3.14159265358979323846 * (double)i) / (double)segs;
        NSPoint pt = NSMakePoint(cx + cos(a) * rx, cy + sin(a) * ry);
        if (i == 0) [p moveToPoint:pt];
        else [p lineToPoint:pt];
    }
    return p;
}

+ (void)fillRect:(NSRect)rect {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr) {
        return;
    }
    _CRColorRGBA c = ctx->_stateStack[ctx->_stateTop].fill;
    cairo_set_source_rgba(ctx->_cr, c.r, c.g, c.b, c.a);
    cairo_rectangle(ctx->_cr, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_fill(ctx->_cr);
}

void NSRectFill(NSRect rect) {
    [NSBezierPath fillRect:rect];
}

- (void)_appendOp:(_CRPathOpType)type point:(NSPoint)point {
    if (_count == _capacity) {
        size_t newCap = _capacity ? _capacity * 2 : 32;
        _CRPathOp *next = (_CRPathOp *)realloc(_ops, newCap * sizeof(_CRPathOp));
        if (!next) {
            return;
        }
        _ops = next;
        _capacity = newCap;
    }
    _ops[_count].type = type;
    _ops[_count].x = point.x;
    _ops[_count].y = point.y;
    _count++;
}

- (void)moveToPoint:(NSPoint)point {
    [self _appendOp:_CRPathOpMoveTo point:point];
}

- (void)lineToPoint:(NSPoint)point {
    [self _appendOp:_CRPathOpLineTo point:point];
}

- (void)_replayOnCairo:(cairo_t *)cr {
    cairo_new_path(cr);
    for (size_t i = 0; i < _count; i++) {
        if (_ops[i].type == _CRPathOpMoveTo) {
            cairo_move_to(cr, _ops[i].x, _ops[i].y);
        } else {
            cairo_line_to(cr, _ops[i].x, _ops[i].y);
        }
    }
}

- (void)stroke {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr || _count == 0) {
        return;
    }
    _CRColorRGBA c = ctx->_stateStack[ctx->_stateTop].stroke;
    cairo_set_source_rgba(ctx->_cr, c.r, c.g, c.b, c.a);
    cairo_set_line_width(ctx->_cr, _lineWidth);
    cairo_set_line_join(ctx->_cr, CAIRO_LINE_JOIN_ROUND);
    cairo_set_line_cap(ctx->_cr, CAIRO_LINE_CAP_ROUND);
    [self _replayOnCairo:ctx->_cr];
    cairo_stroke(ctx->_cr);
}

- (void)fill {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr || _count == 0) {
        return;
    }
    _CRColorRGBA c = ctx->_stateStack[ctx->_stateTop].fill;
    cairo_set_source_rgba(ctx->_cr, c.r, c.g, c.b, c.a);
    [self _replayOnCairo:ctx->_cr];
    cairo_fill(ctx->_cr);
}

@end

/* --- NSFont (Pango-backed) --- */

@implementation NSFont

+ (CGFloat)systemFontSize { return 13.0; }
+ (CGFloat)smallSystemFontSize { return 11.0; }

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize {
    NSFont *f = [[NSFont alloc] init];
    f->_fontName = @"Sans";
    f->_pointSize = fontSize > 0.0 ? fontSize : [self systemFontSize];
    f->_bold = NO;
    return f;
}

+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize {
    NSFont *f = [[NSFont alloc] init];
    f->_fontName = @"Sans";
    f->_pointSize = fontSize > 0.0 ? fontSize : [self systemFontSize];
    f->_bold = YES;
    return f;
}

+ (NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize {
    NSFont *f = [[NSFont alloc] init];
    f->_fontName = fontName ? [fontName copy] : @"Sans";
    f->_pointSize = fontSize > 0.0 ? fontSize : [self systemFontSize];
    f->_bold = NO;
    return f;
}

@end

/* --- Pango + Cairo Text Drawing --- */

static PangoLayout *_cr_create_pango_layout(cairo_t *cr, NSString *text, NSDictionary *attrs, double maxWidth) {
    PangoLayout *layout = pango_cairo_create_layout(cr);
    pango_layout_set_text(layout, text ? [text UTF8String] : "", -1);

    NSFont *font = attrs ? [attrs objectForKey:NSFontAttributeName] : nil;
    PangoFontDescription *desc = pango_font_description_new();
    pango_font_description_set_family(desc, (font && font.fontName) ? [font.fontName UTF8String] : "Sans");
    pango_font_description_set_size(desc, (gint)((font ? font.pointSize : 13.0) * PANGO_SCALE));
    if (font && font.isBold) {
        pango_font_description_set_weight(desc, PANGO_WEIGHT_BOLD);
    }
    pango_layout_set_font_description(layout, desc);
    pango_font_description_free(desc);

    if (maxWidth > 0.0) {
        pango_layout_set_width(layout, (int)(maxWidth * PANGO_SCALE));
        pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END);
    }

    NSParagraphStyle *ps = attrs ? [attrs objectForKey:NSParagraphStyleAttributeName] : nil;
    if (ps) {
        if (ps.alignment == NSTextAlignmentCenter) pango_layout_set_alignment(layout, PANGO_ALIGN_CENTER);
        else if (ps.alignment == NSTextAlignmentRight) pango_layout_set_alignment(layout, PANGO_ALIGN_RIGHT);
        else pango_layout_set_alignment(layout, PANGO_ALIGN_LEFT);
    }
    return layout;
}

@implementation NSString (NSStringDrawing)

- (NSSize)sizeWithAttributes:(NSDictionary *)attrs {
    cairo_surface_t *tmpSurf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
    cairo_t *cr = cairo_create(tmpSurf);
    PangoLayout *layout = _cr_create_pango_layout(cr, self, attrs, 0.0);
    int pw = 0, ph = 0;
    pango_layout_get_pixel_size(layout, &pw, &ph);
    g_object_unref(layout);
    cairo_destroy(cr);
    cairo_surface_destroy(tmpSurf);
    return NSMakeSize((CGFloat)pw, (CGFloat)ph);
}

- (void)drawAtPoint:(NSPoint)point withAttributes:(NSDictionary *)attrs {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr) return;

    cairo_t *cr = ctx->_cr;
    PangoLayout *layout = _cr_create_pango_layout(cr, self, attrs, 0.0);
    int pw = 0, ph = 0;
    pango_layout_get_pixel_size(layout, &pw, &ph);

    NSColor *color = attrs ? [attrs objectForKey:NSForegroundColorAttributeName] : nil;
    cairo_save(cr);
    if (color) {
        cairo_set_source_rgba(cr, color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent);
    } else {
        cairo_set_source_rgba(cr, 0.12, 0.12, 0.12, 1.0);
    }
    /* Unflip Y locally so Pango text draws upright in AppKit bottom-left coordinates */
    cairo_translate(cr, point.x, point.y + (double)ph);
    cairo_scale(cr, 1.0, -1.0);
    pango_cairo_show_layout(cr, layout);
    cairo_restore(cr);
    g_object_unref(layout);
}

- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary *)attrs {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr) return;

    cairo_t *cr = ctx->_cr;
    PangoLayout *layout = _cr_create_pango_layout(cr, self, attrs, rect.size.width);
    int pw = 0, ph = 0;
    pango_layout_get_pixel_size(layout, &pw, &ph);

    NSColor *color = attrs ? [attrs objectForKey:NSForegroundColorAttributeName] : nil;
    cairo_save(cr);
    cairo_rectangle(cr, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_clip(cr);
    if (color) {
        cairo_set_source_rgba(cr, color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent);
    } else {
        cairo_set_source_rgba(cr, 0.12, 0.12, 0.12, 1.0);
    }
    cairo_translate(cr, rect.origin.x, rect.origin.y + rect.size.height);
    cairo_scale(cr, 1.0, -1.0);
    pango_cairo_show_layout(cr, layout);
    cairo_restore(cr);
    g_object_unref(layout);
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
