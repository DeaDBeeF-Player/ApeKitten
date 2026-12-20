/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSGraphicsContext.h>
#import "_CRDrawing.h"
#import "backend/_crb_drawing.h"

typedef struct {
    CGFloat fill[4];
    CGFloat stroke[4];
} _CRGraphicsState;

#define CR_MAX_GSTATE_DEPTH 64
#define CR_MAX_CONTEXT_DEPTH 16

@interface NSGraphicsContext () {
@public
    CGContextRef _cg;
    CGAffineTransform _baseCTM; /* as the context was made, with the flip of an unflipped view */
    _CRGraphicsState _stateStack[CR_MAX_GSTATE_DEPTH];
    int _stateTop;
}
@end

static NSGraphicsContext *g_contextStack[CR_MAX_CONTEXT_DEPTH];
static int g_contextDepth = 0;

void _CRGraphicsContextPush(CGContextRef c, CGFloat height, BOOL flipped) {
    if (g_contextDepth >= CR_MAX_CONTEXT_DEPTH || !c) {
        return;
    }
    CGContextSaveGState(c);
    /* The backend's contexts have (0, 0) at the top left, which is what a flipped view expects. Any other view
       gets the Y axis flipped so (0, 0) is bottom-left like macOS AppKit. Text and image drawing look at
       the matrix to see which way Y points. */
    if (!flipped) {
        CGContextTranslateCTM(c, 0.0, height);
        CGContextScaleCTM(c, 1.0, -1.0);
    }

    NSGraphicsContext *ctx = [[NSGraphicsContext alloc] init];
    ctx->_cg = c;
    ctx->_baseCTM = _crb_get_ctm(c);
    ctx->_stateTop = 0;
    ctx->_stateStack[0] = (_CRGraphicsState){ { 0.0, 0.0, 0.0, 1.0 }, { 0.0, 0.0, 0.0, 1.0 } };

    g_contextStack[g_contextDepth++] = ctx;
}

void _CRGraphicsContextPop(void) {
    if (g_contextDepth <= 0) {
        return;
    }
    NSGraphicsContext *ctx = g_contextStack[--g_contextDepth];
    g_contextStack[g_contextDepth] = nil;
    if (ctx && ctx->_cg) {
        CGContextRestoreGState(ctx->_cg);
        ctx->_cg = NULL;
    }
}

void _CRGraphicsContextResetCTM(void) {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (ctx && ctx->_cg) {
        _crb_set_ctm(ctx->_cg, ctx->_baseCTM);
    }
}

BOOL _CRGetCurrentColor(BOOL stroke, CGFloat rgba[4]) {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx) return NO;
    const _CRGraphicsState *s = &ctx->_stateStack[ctx->_stateTop];
    for (int i = 0; i < 4; i++) rgba[i] = stroke ? s->stroke[i] : s->fill[i];
    return YES;
}

void _CRSetCurrentColor(BOOL stroke, const CGFloat rgba[4]) {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx) return;
    _CRGraphicsState *s = &ctx->_stateStack[ctx->_stateTop];
    for (int i = 0; i < 4; i++) (stroke ? s->stroke : s->fill)[i] = rgba[i];
}

@implementation NSGraphicsContext

+ (NSGraphicsContext *)currentContext {
    if (g_contextDepth <= 0) {
        return nil;
    }
    return g_contextStack[g_contextDepth - 1];
}

+ (void)saveGraphicsState {
    [[self currentContext] saveGraphicsState];
}

+ (void)restoreGraphicsState {
    [[self currentContext] restoreGraphicsState];
}

- (CGContextRef)CGContext {
    return _cg;
}

- (void)saveGraphicsState {
    if (_cg) {
        CGContextSaveGState(_cg);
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
    if (_cg) {
        CGContextRestoreGState(_cg);
    }
}

@end
