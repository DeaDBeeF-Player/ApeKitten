#ifndef CRIOLLO_FOUNDATION_NSGEOMETRY_H
#define CRIOLLO_FOUNDATION_NSGEOMETRY_H

#import <Foundation/NSObjCRuntime.h>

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

#endif /* CRIOLLO_FOUNDATION_NSGEOMETRY_H */
