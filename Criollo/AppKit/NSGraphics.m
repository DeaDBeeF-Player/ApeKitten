#import <AppKit/NSGraphicsContext.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSBezierPath.h>
#import <cairo.h>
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
