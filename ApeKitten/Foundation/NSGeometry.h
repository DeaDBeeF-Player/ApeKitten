/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSGEOMETRY_H
#define APEKITTEN_FOUNDATION_NSGEOMETRY_H

#import <Foundation/NSObjCRuntime.h>

NS_ASSUME_NONNULL_BEGIN

typedef double CGFloat;

typedef struct _NSPoint {
    CGFloat x;
    CGFloat y;
} NSPoint;

typedef struct _NSSize {
    CGFloat width;
    CGFloat height;
} NSSize;

typedef struct _NSRect {
    NSPoint origin;
    NSSize size;
} NSRect;

typedef struct _NSEdgeInsets {
    CGFloat top;
    CGFloat left;
    CGFloat bottom;
    CGFloat right;
} NSEdgeInsets;

static inline NSPoint NSMakePoint(CGFloat x, CGFloat y) {
    NSPoint p = { x, y };
    return p;
}

static inline NSSize NSMakeSize(CGFloat w, CGFloat h) {
    NSSize s = { w, h };
    return s;
}

static inline NSRect NSMakeRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    NSRect r = { { x, y }, { w, h } };
    return r;
}

static inline NSEdgeInsets NSEdgeInsetsMake(CGFloat top, CGFloat left, CGFloat bottom, CGFloat right) {
    NSEdgeInsets e = { top, left, bottom, right };
    return e;
}

static const NSRect NSZeroRect = { { 0.0, 0.0 }, { 0.0, 0.0 } };
static const NSPoint NSZeroPoint = { 0.0, 0.0 };
static const NSSize NSZeroSize = { 0.0, 0.0 };

typedef NSPoint CGPoint;
typedef NSSize CGSize;
typedef NSRect CGRect;
typedef const void *CGColorRef;

static const CGPoint CGPointZero = { 0.0, 0.0 };
static const CGSize CGSizeZero = { 0.0, 0.0 };
static const CGRect CGRectZero = { { 0.0, 0.0 }, { 0.0, 0.0 } };
/* No rectangle at all, not even an empty one */
static const CGRect CGRectNull = { { __builtin_inf(), __builtin_inf() }, { 0.0, 0.0 } };

static inline BOOL CGRectIsNull(CGRect rect) {
    return rect.origin.x == __builtin_inf() || rect.origin.y == __builtin_inf();
}

static inline CGPoint CGPointMake(CGFloat x, CGFloat y) {
    return NSMakePoint(x, y);
}

static inline CGSize CGSizeMake(CGFloat w, CGFloat h) {
    return NSMakeSize(w, h);
}

static inline CGRect CGRectMake(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    return NSMakeRect(x, y, w, h);
}

static inline CGFloat NSMinX(NSRect r) { return r.origin.x; }
static inline CGFloat NSMinY(NSRect r) { return r.origin.y; }
static inline CGFloat NSMaxX(NSRect r) { return r.origin.x + r.size.width; }
static inline CGFloat NSMaxY(NSRect r) { return r.origin.y + r.size.height; }
static inline CGFloat NSMidX(NSRect r) { return r.origin.x + r.size.width * 0.5; }
static inline CGFloat NSMidY(NSRect r) { return r.origin.y + r.size.height * 0.5; }
static inline CGFloat NSWidth(NSRect r) { return r.size.width; }
static inline CGFloat NSHeight(NSRect r) { return r.size.height; }

static inline NSRect NSInsetRect(NSRect r, CGFloat dX, CGFloat dY) {
    return NSMakeRect(r.origin.x + dX, r.origin.y + dY, r.size.width - 2.0 * dX, r.size.height - 2.0 * dY);
}

static inline BOOL NSPointInRect(NSPoint p, NSRect r) {
    return p.x >= r.origin.x && p.x < (r.origin.x + r.size.width) &&
           p.y >= r.origin.y && p.y < (r.origin.y + r.size.height);
}

static inline BOOL NSEqualPoints(NSPoint a, NSPoint b) {
    return a.x == b.x && a.y == b.y;
}

static inline BOOL NSEqualSizes(NSSize a, NSSize b) {
    return a.width == b.width && a.height == b.height;
}

static inline BOOL NSEqualRects(NSRect a, NSRect b) {
    return NSEqualPoints(a.origin, b.origin) && NSEqualSizes(a.size, b.size);
}

/* Is `b` inside `a` (the edges may touch)? Never when one of them is empty: a width or height of 0 or less */
static inline BOOL NSContainsRect(NSRect a, NSRect b) {
    if (a.size.width <= 0 || a.size.height <= 0 || b.size.width <= 0 || b.size.height <= 0) return NO;
    return !(NSMinX(b) < NSMinX(a) || NSMinY(b) < NSMinY(a) || NSMaxX(b) > NSMaxX(a) || NSMaxY(b) > NSMaxY(a));
}

static inline NSRect NSOffsetRect(NSRect r, CGFloat dX, CGFloat dY) {
    return NSMakeRect(r.origin.x + dX, r.origin.y + dY, r.size.width, r.size.height);
}

static inline BOOL NSIsEmptyRect(NSRect r) { return !(r.size.width > 0 && r.size.height > 0); }

/* The part which both have, all zeros when there is none */
static inline NSRect NSIntersectionRect(NSRect a, NSRect b) {
    CGFloat x0 = NSMinX(a) > NSMinX(b) ? NSMinX(a) : NSMinX(b), x1 = NSMaxX(a) < NSMaxX(b) ? NSMaxX(a) : NSMaxX(b);
    CGFloat y0 = NSMinY(a) > NSMinY(b) ? NSMinY(a) : NSMinY(b), y1 = NSMaxY(a) < NSMaxY(b) ? NSMaxY(a) : NSMaxY(b);
    if (NSIsEmptyRect(a) || NSIsEmptyRect(b) || x1 <= x0 || y1 <= y0) return NSMakeRect(0, 0, 0, 0);
    return NSMakeRect(x0, y0, x1 - x0, y1 - y0);
}

/* The smallest rectangle around both, an empty one does not count */
static inline NSRect NSUnionRect(NSRect a, NSRect b) {
    if (NSIsEmptyRect(a)) return NSIsEmptyRect(b) ? NSMakeRect(0, 0, 0, 0) : b;
    if (NSIsEmptyRect(b)) return a;
    CGFloat x0 = NSMinX(a) < NSMinX(b) ? NSMinX(a) : NSMinX(b), x1 = NSMaxX(a) > NSMaxX(b) ? NSMaxX(a) : NSMaxX(b);
    CGFloat y0 = NSMinY(a) < NSMinY(b) ? NSMinY(a) : NSMinY(b), y1 = NSMaxY(a) > NSMaxY(b) ? NSMaxY(a) : NSMaxY(b);
    return NSMakeRect(x0, y0, x1 - x0, y1 - y0);
}

static inline CGRect NSRectToCGRect(NSRect r) { return r; }
static inline NSRect NSRectFromCGRect(CGRect r) { return r; }
static inline CGPoint NSPointToCGPoint(NSPoint p) { return p; }
static inline NSPoint NSPointFromCGPoint(CGPoint p) { return p; }
static inline CGSize NSSizeToCGSize(NSSize s) { return s; }
static inline NSSize NSSizeFromCGSize(CGSize s) { return s; }

static inline BOOL CGSizeEqualToSize(CGSize a, CGSize b) { return NSEqualSizes(a, b); }
static inline BOOL CGRectContainsPoint(CGRect r, CGPoint p) { return NSPointInRect(p, r); }
static inline CGRect CGRectInset(CGRect r, CGFloat dx, CGFloat dy) { return NSInsetRect(r, dx, dy); }

static inline BOOL CGRectIntersectsRect(CGRect a, CGRect b) {
    return !(NSMaxX(a) <= NSMinX(b) || NSMaxX(b) <= NSMinX(a) ||
             NSMaxY(a) <= NSMinY(b) || NSMaxY(b) <= NSMinY(a));
}

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSGEOMETRY_H */
