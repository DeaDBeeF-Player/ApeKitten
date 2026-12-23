/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSAppKitCompat.h>
#import <AppKit/NSBezierPath.h>
#import <AppKit/NSGraphicsContext.h>
#import "_CRDrawing.h"
#import "backend/_crb_drawing.h"
#import <math.h>
#import <stdlib.h>
#import <string.h>

typedef enum {
    _CRPathOpMoveTo = 0,
    _CRPathOpLineTo = 1,
    _CRPathOpCurveTo = 2 /* x, y is the end point; x1, y1 and x2, y2 the control points */
} _CRPathOpType;

typedef struct {
    _CRPathOpType type;
    double x;
    double y;
    double x1;
    double y1;
    double x2;
    double y2;
} _CRPathOp;

static CGFloat g_defaultLineWidth = 1.0;
static NSWindingRule g_defaultWindingRule = NSWindingRuleNonZero;

@implementation NSBezierPath {
    _CRPathOp *_ops;
    size_t _count;
    size_t _capacity;
}

+ (CGFloat)defaultLineWidth { return g_defaultLineWidth; }
+ (void)setDefaultLineWidth:(CGFloat)lineWidth { g_defaultLineWidth = lineWidth; }
+ (NSWindingRule)defaultWindingRule { return g_defaultWindingRule; }
+ (void)setDefaultWindingRule:(NSWindingRule)windingRule { g_defaultWindingRule = windingRule; }

- (instancetype)init {
    self = [super init];
    if (self) {
        _lineWidth = g_defaultLineWidth;
        _windingRule = g_defaultWindingRule;
    }
    return self;
}

- (void)dealloc {
    free(_ops);
}

/* A path of its own: more points and another line width of one leave the other alone */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSBezierPath *copy = [[[self class] alloc] init];
    copy->_lineWidth = _lineWidth;
    copy->_windingRule = _windingRule;
    if (_count > 0) {
        copy->_ops = (_CRPathOp *)malloc(_count * sizeof(_CRPathOp));
        if (!copy->_ops) return copy;
        memcpy(copy->_ops, _ops, _count * sizeof(_CRPathOp));
        copy->_count = copy->_capacity = _count;
    }
    return copy;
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

+ (NSBezierPath *)bezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)xRadius yRadius:(CGFloat)yRadius {
    CGFloat rx = xRadius, ry = yRadius;
    if (rx > rect.size.width / 2) rx = rect.size.width / 2;
    if (ry > rect.size.height / 2) ry = rect.size.height / 2;
    if (rx <= 0.0 || ry <= 0.0) return [self bezierPathWithRect:rect];

    /* Paths only have lines: each corner is a quarter ellipse of short segments */
    NSBezierPath *p = [self bezierPath];
    const int segs = 10;
    CGFloat minX = rect.origin.x, minY = rect.origin.y;
    CGFloat maxX = minX + rect.size.width, maxY = minY + rect.size.height;
    /* corner centres and the start angle of each quarter, going round counter-clockwise from the bottom right */
    CGFloat cx[4] = { maxX - rx, maxX - rx, minX + rx, minX + rx };
    CGFloat cy[4] = { minY + ry, maxY - ry, maxY - ry, minY + ry };
    for (int c = 0; c < 4; c++) {
        for (int i = 0; i <= segs; i++) {
            double a = (M_PI / 2.0) * ((double)c - 1.0 + (double)i / (double)segs);
            NSPoint pt = NSMakePoint(cx[c] + cos(a) * rx, cy[c] + sin(a) * ry);
            if (c == 0 && i == 0) [p moveToPoint:pt];
            else [p lineToPoint:pt];
        }
    }
    [p lineToPoint:NSMakePoint(maxX - rx, minY)]; /* back to the start */
    return p;
}

+ (void)strokeLineFromPoint:(NSPoint)point1 toPoint:(NSPoint)point2 {
    NSBezierPath *p = [self bezierPath];
    [p moveToPoint:point1];
    [p lineToPoint:point2];
    [p stroke];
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
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    CGFloat rgba[4];
    if (!cg || !_CRGetCurrentColor(NO, rgba)) {
        return;
    }
    CGContextAddRect(cg, NSRectToCGRect(rect));
    _crb_fill_path(cg, rgba);
}

+ (void)strokeRect:(NSRect)rect {
    NSBezierPath *p = [self bezierPathWithRect:rect];
    [p stroke];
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

- (void)curveToPoint:(NSPoint)endPoint controlPoint1:(NSPoint)controlPoint1 controlPoint2:(NSPoint)controlPoint2 {
    [self _appendOp:_CRPathOpCurveTo point:endPoint];
    _ops[_count - 1].x1 = controlPoint1.x;
    _ops[_count - 1].y1 = controlPoint1.y;
    _ops[_count - 1].x2 = controlPoint2.x;
    _ops[_count - 1].y2 = controlPoint2.y;
}

- (void)appendBezierPathWithRect:(NSRect)rect {
    [self moveToPoint:NSMakePoint(rect.origin.x, rect.origin.y)];
    [self lineToPoint:NSMakePoint(rect.origin.x + rect.size.width, rect.origin.y)];
    [self lineToPoint:NSMakePoint(rect.origin.x + rect.size.width, rect.origin.y + rect.size.height)];
    [self lineToPoint:NSMakePoint(rect.origin.x, rect.origin.y + rect.size.height)];
    [self lineToPoint:NSMakePoint(rect.origin.x, rect.origin.y)];
}

static void _cr_include(double range[2], double value) {
    range[0] = fmin(range[0], value);
    range[1] = fmax(range[1], value);
}

/* The turning points of a curve in one direction */
static void _cr_include_curve(double range[2], double p0, double p1, double p2, double p3) {
    /* a t^2 + 2 b t + c, a third of the derivative */
    double a = p3 - 3 * p2 + 3 * p1 - p0, b = p2 - 2 * p1 + p0, c = p1 - p0, at[2] = { -1, -1 };
    if (fabs(a) < 1e-12) {
        if (b != 0) at[0] = -c / (2 * b);
    } else if (b * b >= a * c) {
        double root = sqrt(b * b - a * c);
        at[0] = (-b + root) / a;
        at[1] = (-b - root) / a;
    }
    for (int i = 0; i < 2; i++) {
        double t = at[i], u = 1 - t;
        if (t > 0 && t < 1) _cr_include(range, u * u * u * p0 + 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t * p3);
    }
}

- (NSRect)bounds {
    if (_count == 0) return NSZeroRect;
    double x[2] = { INFINITY, -INFINITY }, y[2] = { INFINITY, -INFINITY };
    for (size_t i = 0; i < _count; i++) {
        const _CRPathOp *op = &_ops[i];
        _cr_include(x, op->x);
        _cr_include(y, op->y);
        if (op->type != _CRPathOpCurveTo) continue;
        double fromX = i ? _ops[i - 1].x : op->x1, fromY = i ? _ops[i - 1].y : op->y1;
        _cr_include(x, fromX);
        _cr_include(y, fromY);
        _cr_include_curve(x, fromX, op->x1, op->x2, op->x);
        _cr_include_curve(y, fromY, op->y1, op->y2, op->y);
    }
    return NSMakeRect(x[0], y[0], x[1] - x[0], y[1] - y[0]);
}

- (void)transformUsingAffineTransform:(NSAffineTransform *)transform {
    for (size_t i = 0; i < _count; i++) {
        NSPoint p = [transform transformPoint:NSMakePoint(_ops[i].x, _ops[i].y)];
        _ops[i].x = p.x;
        _ops[i].y = p.y;
        if (_ops[i].type == _CRPathOpCurveTo) {
            NSPoint p1 = [transform transformPoint:NSMakePoint(_ops[i].x1, _ops[i].y1)];
            NSPoint p2 = [transform transformPoint:NSMakePoint(_ops[i].x2, _ops[i].y2)];
            _ops[i].x1 = p1.x;
            _ops[i].y1 = p1.y;
            _ops[i].x2 = p2.x;
            _ops[i].y2 = p2.y;
        }
    }
}

- (NSBezierPath *)_pathTransformedBy:(NSAffineTransform *)transform {
    NSBezierPath *path = [NSBezierPath bezierPath];
    path.lineWidth = _lineWidth;
    path.windingRule = _windingRule;
    if (_count) {
        path->_ops = (_CRPathOp *)malloc(_count * sizeof(_CRPathOp));
        if (path->_ops) {
            memcpy(path->_ops, _ops, _count * sizeof(_CRPathOp));
            path->_count = path->_capacity = _count;
        }
    }
    [path transformUsingAffineTransform:transform];
    return path;
}

/* Makes this path the current path of the context */
- (void)_replayOn:(CGContextRef)cg {
    CGContextBeginPath(cg);
    for (size_t i = 0; i < _count; i++) {
        if (_ops[i].type == _CRPathOpCurveTo) {
            /* without a current point (AppKit raises there) the curve starts at its first control point */
            if (i == 0) CGContextMoveToPoint(cg, _ops[i].x1, _ops[i].y1);
            CGContextAddCurveToPoint(cg, _ops[i].x1, _ops[i].y1, _ops[i].x2, _ops[i].y2, _ops[i].x, _ops[i].y);
        } else if (_ops[i].type == _CRPathOpMoveTo || i == 0) {
            CGContextMoveToPoint(cg, _ops[i].x, _ops[i].y);
        } else {
            CGContextAddLineToPoint(cg, _ops[i].x, _ops[i].y);
        }
    }
}

- (void)setClip {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg || _count == 0) return;
    [self _replayOn:cg];
    if (_windingRule == NSWindingRuleEvenOdd) CGContextEOClip(cg);
    else CGContextClip(cg);
}

- (void)stroke {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    CGFloat rgba[4];
    if (!cg || _count == 0 || !_CRGetCurrentColor(YES, rgba)) {
        return;
    }
    CGContextSaveGState(cg); /* the line attributes of the path are not left behind in the context */
    if (_lineWidth > 0.0) {
        CGContextSetLineWidth(cg, _lineWidth);
    } else {
        _crb_set_hairline(cg);
    }
    CGContextSetLineJoin(cg, kCGLineJoinRound);
    CGContextSetLineCap(cg, kCGLineCapRound);
    [self _replayOn:cg];
    _crb_stroke_path(cg, rgba);
    CGContextRestoreGState(cg);
}

- (void)fill {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    CGFloat rgba[4];
    if (!cg || _count == 0 || !_CRGetCurrentColor(NO, rgba)) {
        return;
    }
    [self _replayOn:cg];
    if (_windingRule == NSWindingRuleEvenOdd) _crb_eofill_path(cg, rgba);
    else _crb_fill_path(cg, rgba);
}

@end
