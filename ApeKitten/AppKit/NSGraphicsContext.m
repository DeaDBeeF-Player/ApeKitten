/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSColor.h>
#import <AppKit/NSGraphicsContext.h>
#import <AppKit/NSImage.h>
#import "_CRDrawing.h"
#import "backend/_crb_drawing.h"
#import <pthread.h>
#import <stdlib.h>

#define CR_MAX_CONTEXT_DEPTH 16

/* The whole graphics state, with the colours which NSColor sets, is that of the CGContext */
@interface NSGraphicsContext () {
@public
    CGContextRef _cg;
    CGAffineTransform _baseCTM; /* as the context was made, with the flip of an unflipped view */
    CGFloat _height;
    BOOL _ownsCG; /* the pop releases _cg */
}
@end

/* The context stack of a thread, as +[NSGraphicsContext currentContext] is per thread in AppKit. ARC has no strong
   thread-local objects: each entry holds a retained reference. A thread has a stack only while something is pushed;
   what a thread which ends leaves behind is popped by the destructor of the key. */
typedef struct {
    void *contexts[CR_MAX_CONTEXT_DEPTH];
    int depth;
} _CRContextStack;

static pthread_key_t g_stackKey;
static pthread_once_t g_stackOnce = PTHREAD_ONCE_INIT;
static pthread_t g_mainThread;

__attribute__((constructor)) static void _cr_remember_main_thread(void) {
    g_mainThread = pthread_self();
}

BOOL _CRIsMainThread(void) {
    return pthread_equal(pthread_self(), g_mainThread) != 0;
}

static void _cr_stack_pop(_CRContextStack *stack) {
    NSGraphicsContext *ctx = (__bridge_transfer NSGraphicsContext *)stack->contexts[--stack->depth];
    if (ctx->_cg) {
        CGContextRestoreGState(ctx->_cg);
        if (ctx->_ownsCG) CGContextRelease(ctx->_cg);
        ctx->_cg = NULL;
    }
}

static void _cr_stack_destroy(void *value) {
    _CRContextStack *stack = value;
    /* POSIX calls this only for a value which is not NULL; winpthreads also for a key which was set to NULL */
    if (!stack) return;
    while (stack->depth > 0) _cr_stack_pop(stack);
    free(stack);
}

static void _cr_stack_make_key(void) {
    pthread_key_create(&g_stackKey, _cr_stack_destroy);
}

static _CRContextStack *_cr_stack(void) {
    pthread_once(&g_stackOnce, _cr_stack_make_key);
    return pthread_getspecific(g_stackKey);
}

static BOOL _cr_push(CGContextRef c, CGFloat height, BOOL flipped, BOOL ownsCG) {
    if (!c) return NO;
    _CRContextStack *stack = _cr_stack();
    if (!stack) {
        stack = calloc(1, sizeof(*stack));
        if (!stack || pthread_setspecific(g_stackKey, stack) != 0) {
            free(stack);
            return NO;
        }
    }
    if (stack->depth >= CR_MAX_CONTEXT_DEPTH) return NO;
    CGContextSaveGState(c);
    /* The backend's contexts have (0, 0) at the top left, which is what a flipped view expects. Any other view
       gets the Y axis flipped so (0, 0) is bottom-left like macOS AppKit. Text and image drawing have to know
       which way Y points. */
    if (!flipped) {
        CGContextTranslateCTM(c, 0.0, height);
        CGContextScaleCTM(c, 1.0, -1.0);
    }
    _crb_set_flipped(c, flipped);
    /* the drawing starts with black, whatever was drawn into the context before */
    CGContextSetRGBFillColor(c, 0.0, 0.0, 0.0, 1.0);
    CGContextSetRGBStrokeColor(c, 0.0, 0.0, 0.0, 1.0);

    NSGraphicsContext *ctx = [[NSGraphicsContext alloc] init];
    ctx->_cg = c;
    ctx->_baseCTM = _crb_get_ctm(c);
    ctx->_height = height;
    ctx->_ownsCG = ownsCG;

    stack->contexts[stack->depth++] = (__bridge_retained void *)ctx;
    return YES;
}

void _CRGraphicsContextPush(CGContextRef c, CGFloat height, BOOL flipped) {
    _cr_push(c, height, flipped, NO);
}

void _CRGraphicsContextPushOwned(CGContextRef c, CGFloat height, BOOL flipped) {
    if (!_cr_push(c, height, flipped, YES) && c) CGContextRelease(c);
}

void _CRGraphicsContextPop(void) {
    _CRContextStack *stack = _cr_stack();
    if (!stack) return;
    if (stack->depth > 0) _cr_stack_pop(stack);
    if (stack->depth == 0) {
        pthread_setspecific(g_stackKey, NULL);
        free(stack);
    }
}

void _CRGraphicsContextResetCTM(void) {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (ctx && ctx->_cg) {
        _crb_set_ctm(ctx->_cg, ctx->_baseCTM);
    }
}

/* The picture of a pattern (NULL: it has nothing to draw), and the transform from its pixels, for a pattern whose first
   picture stands upright on `bottom` at x = 0 in the space of `base` */
static CGImageRef _cr_pattern_tile(NSColor *pattern, CGAffineTransform base, BOOL flipped, CGFloat bottom,
                                   CGAffineTransform *place) {
    *place = base;
    NSImage *image = _CRColorPattern(pattern);
    NSSize size = image.size;
    CGImageRef tile = image ? [image CGImageForProposedRect:NULL context:nil hints:nil] : NULL;
    double w = tile ? (double)CGImageGetWidth(tile) : 0, h = tile ? (double)CGImageGetHeight(tile) : 0;
    if (!(w > 0) || !(h > 0) || !(size.width > 0) || !(size.height > 0)) return NULL;
    /* the first row of pixels is the upper end of the picture */
    double sx = size.width / w, sy = (flipped ? size.height : -size.height) / h;
    double top = flipped ? bottom - size.height : bottom + size.height;
    *place = (CGAffineTransform){ base.a * sx, base.b * sx, base.c * sy, base.d * sy, base.c * top + base.tx,
                                  base.d * top + base.ty };
    return tile;
}

void _CRSetCurrentPattern(BOOL stroke, NSColor *pattern) {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cg) return;
    BOOL flipped = CGContextIsFlipped(ctx->_cg) != 0;
    CGAffineTransform place;
    CGImageRef tile = _cr_pattern_tile(pattern, ctx->_baseCTM, flipped, flipped ? ctx->_height : 0, &place);
    _crb_set_pattern(ctx->_cg, stroke, tile, place);
}

void _CRSetCurrentColor(BOOL stroke, const CGFloat rgba[4]) {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (stroke) CGContextSetRGBStrokeColor(cg, rgba[0], rgba[1], rgba[2], rgba[3]);
    else CGContextSetRGBFillColor(cg, rgba[0], rgba[1], rgba[2], rgba[3]);
}

void _CRPaintPathWithPattern(CGContextRef c, BOOL stroke, BOOL evenOdd, NSColor *pattern, CGAffineTransform base,
                             BOOL flipped, CGFloat bottom, CGFloat alpha) {
    CGAffineTransform place;
    CGImageRef tile = _cr_pattern_tile(pattern, base, flipped, bottom, &place);
    _crb_paint_path_pattern(c, stroke, evenOdd, tile, place, alpha);
}

@implementation NSGraphicsContext

+ (NSGraphicsContext *)currentContext {
    _CRContextStack *stack = _cr_stack();
    if (!stack || stack->depth <= 0) {
        return nil;
    }
    return (__bridge NSGraphicsContext *)stack->contexts[stack->depth - 1];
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
}

- (void)restoreGraphicsState {
    if (_cg) {
        CGContextRestoreGState(_cg);
    }
}

@end
