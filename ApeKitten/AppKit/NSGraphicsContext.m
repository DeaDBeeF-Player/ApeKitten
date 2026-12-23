/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSGraphicsContext.h>
#import "_CRDrawing.h"
#import "backend/_crb_drawing.h"
#import <pthread.h>
#import <stdlib.h>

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

    NSGraphicsContext *ctx = [[NSGraphicsContext alloc] init];
    ctx->_cg = c;
    ctx->_baseCTM = _crb_get_ctm(c);
    ctx->_stateTop = 0;
    ctx->_stateStack[0] = (_CRGraphicsState){ { 0.0, 0.0, 0.0, 1.0 }, { 0.0, 0.0, 0.0, 1.0 } };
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
