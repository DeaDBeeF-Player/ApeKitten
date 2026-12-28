/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The layout of views: the constraint solver over a view tree, autoresizing masks, intrinsic and fitting sizes. The
 * widgets are reached through the _crb_ functions of backend/_crb_layout.h; the backend's measure and allocate
 * callbacks call the _CRViewLayout* functions here.
 */

#import "_CRViewLayout.h"
#import "_CRView.h"
#import "_CRWindow.h"
#define CR_CASSOWARY_IMPLEMENTATION
#import "CRCassowary.h"
#import "backend/_crb_view.h"
#import "backend/_crb_text.h"
#import <objc/runtime.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <math.h>

/* AppKit holds the size of a window at this priority (NSLayoutPriorityWindowSizeStayPut): what is stronger, such as the
   resistance of a control against being compressed (750), makes the window larger, and what is not gives way (a
   constraint of the same priority too) */
#define CR_WINDOW_SIZE_PRIORITY 500.5

/* The priority of the least size the toolkit gives a control, for its resistance against being compressed: AppKit has
   no such size, so a control which gives way to the size of the window gives way with it too */
static double _cr_minimum_priority(double resistance) {
    return resistance >= CR_WINDOW_SIZE_PRIORITY ? 900.0 : resistance;
}

/* A view which is laid out as the root of its tree: not in a view's widget whose solver includes it */
static BOOL _cr_peer_is_al_root(CRViewPeer peer) {
    if (!peer) return NO;
    CRViewPeer parent = _crb_view_parent(peer);
    if (!parent || !_crb_view_hosts_subviews(parent)) return YES;
    return _crb_view_has_custom_layout(parent);
}

/* --- Unified Tree-Wide Cassowary Auto Layout Engine --- */

typedef struct {
    NSView * __unsafe_unretained view;
    int parentIdx;
    cr_var_t vL, vT, vW, vH;
    BOOL isLeaf;
    BOOL isWrapping;
    BOOL hasIntrinsicW;
    BOOL hasIntrinsicH;
    int minW, natW, minH, natH;
    cr_cons_t cMinH, cCrH, cHugH;
    BOOL hasExplicitX;
    BOOL hasExplicitY;
    BOOL hasExplicitW; // a width constraint of its own (not a position)
    BOOL hasExplicitH;
    BOOL inContainer;
    BOOL visible;
    BOOL leftOut; // hidden in a stack view (or a hidden row of a grid), or in such a view: it takes no room
    cr_var_t vBase; // first text baseline, made on demand; 0 when there is none
} _CRLayoutNode;

struct _CRLayoutSolveCtx {
    cr_solver_t *solver;
    _CRLayoutNode *nodes;
    int count;
    int cap;
    BOOL isMeasure;
};

static int _cr_layout_ctx_find(_CRLayoutSolveCtx *ctx, NSView *view) {
    for (int i = 0; i < ctx->count; i++) {
        if (ctx->nodes[i].view == view) return i;
    }
    return -1;
}

void _cr_layout_ctx_get_vars(_CRLayoutSolveCtx *ctx, NSView *view,
                             uint32_t *outL, uint32_t *outT, uint32_t *outW, uint32_t *outH) {
    int idx = _cr_layout_ctx_find(ctx, view);
    if (idx < 0) {
        if (outL) *outL = 0;
        if (outT) *outT = 0;
        if (outW) *outW = 0;
        if (outH) *outH = 0;
        return;
    }
    if (outL) *outL = ctx->nodes[idx].vL;
    if (outT) *outT = ctx->nodes[idx].vT;
    if (outW) *outW = ctx->nodes[idx].vW;
    if (outH) *outH = ctx->nodes[idx].vH;
}

BOOL _cr_layout_ctx_intrinsic(_CRLayoutSolveCtx *ctx, NSView *view, BOOL vertical, int *size) {
    int idx = _cr_layout_ctx_find(ctx, view);
    if (idx < 0) return NO;
    _CRLayoutNode *nd = &ctx->nodes[idx];
    if (size) *size = vertical ? nd->natH : nd->natW;
    /* a stack or grid is as large as what is in it */
    if (!nd->isLeaf) return [view isKindOfClass:[NSStackView class]] || [view isKindOfClass:[NSGridView class]];
    return vertical ? nd->hasIntrinsicH : nd->hasIntrinsicW;
}

uint32_t _cr_layout_ctx_new_var(_CRLayoutSolveCtx *ctx) {
    return cr_var_new(ctx->solver);
}

int _cr_layout_ctx_add_eq(_CRLayoutSolveCtx *ctx,
                          const uint32_t *vars, const double *coeffs, int n,
                          double constant, int rel, double priority) {
    if (n <= 0 || n > 16) return -1;
    cr_term_t terms[16];
    for (int i = 0; i < n; i++) {
        terms[i].var = vars[i];
        terms[i].coeff = coeffs[i];
    }
    cr_rel_t r = rel < 0 ? CR_LE : (rel > 0 ? CR_GE : CR_EQ);
    return cr_add_constraint(ctx->solver, terms, n, constant, r, priority, NULL);
}

/* The variable holding the first text baseline of a view, or 0 when neither the view nor a descendant has
   one. A container takes the baseline of its first subview that has one. */
uint32_t _cr_layout_ctx_baseline_var(_CRLayoutSolveCtx *ctx, NSView *view) {
    int idx = _cr_layout_ctx_find(ctx, view);
    if (idx < 0 || ctx->nodes[idx].leftOut) return 0;
    _CRLayoutNode *nd = &ctx->nodes[idx];
    if (nd->vBase) return nd->vBase;

    int natH = 0, natBase = -1;
    CRViewPeer peer = [view _peer];
    if ([view isKindOfClass:[NSSlider class]]) {
        /* A level slider has a baseline as if it had a text, so that its track is at the middle of the text beside it: 6
           points below its centre, 4 for a small or mini one (macOS 27). That is where a centred text of the system font
           has it, for the regular size a point lower; other fonts have it elsewhere. An upright one has none. */
        if ([(NSSlider *)view isVertical]) return 0;
        NSUInteger size = ((NSSlider *)view).controlSize;
        BOOL regular = size != NSControlSizeSmall && size != NSControlSizeMini;
        CGFloat points = regular ? 13.0 : size == NSControlSizeSmall ? 11.0 : 10.0, ascent = 0, descent = 0;
        _crb_font_metrics([NSFont systemFontOfSize:points].familyName, points, 0, &ascent, &descent, NULL);
        natBase = MAX(0, (int)round((ascent - descent) / 2.0)) + (regular ? 1 : 0);
    } else if ([view isKindOfClass:[NSTextField class]] && [(NSTextField *)view _isDrawnLabel]) {
        /* (the baseline of the first line; the height share is that of a wrapping label: from the top) */
        NSTextField *label = (NSTextField *)view;
        int minW = 0, natW = 0;
        [label _drawnMinWidth:&minW naturalWidth:&natW];
        natH = [label _drawnHeightForWidth:natW];
        natBase = [label _drawnBaselineForWidth:natW height:natH];
    } else if (view->_hidden && nd->isLeaf) {
        natH = view->_hiddenNatH;
        natBase = natH > 0 ? view->_hiddenBaseline : -1;
    } else if (peer) {
        _crb_view_measure_baseline(peer, &natH, &natBase);
    }
    if (natBase >= 0) {
        nd->vBase = cr_var_new(ctx->solver);
        /* Controls centre their text in extra height. The height of a wrapping label depends on its width,
           so there the offset is taken from the top. */
        double heightShare = nd->isWrapping ? 0.0 : 0.5;
        cr_term_t terms[3] = { { nd->vBase, 1.0 }, { nd->vT, -1.0 }, { nd->vH, -heightShare } };
        cr_add_constraint(ctx->solver, terms, 3, -((double)natBase - heightShare * (double)natH), CR_EQ,
                          CR_REQUIRED, NULL);
        return nd->vBase;
    }

    for (NSView *sub in view.subviews) {
        cr_var_t base = _cr_layout_ctx_baseline_var(ctx, sub);
        if (base) {
            nd->vBase = base;
            break;
        }
    }
    return nd->vBase;
}

/* How far above the bottom of a label of several lines the baseline of the last one is, or -1 for any other view (the
   first baseline is the last one too) */
static double _cr_last_baseline_from_bottom(_CRLayoutNode *nd) {
    if (![nd->view isKindOfClass:[NSTextField class]]) return -1.0;
    NSTextField *label = (NSTextField *)nd->view;
    if (!nd->isWrapping && [label.stringValue rangeOfString:@"\n"].location == NSNotFound) return -1.0;
    int natH = 0, natBase = -1;
    if ([label _isDrawnLabel]) {
        int minW = 0, natW = 0;
        [label _drawnMinWidth:&minW naturalWidth:&natW];
        natH = [label _drawnHeightForWidth:natW];
        natBase = [label _drawnBaselineForWidth:natW height:natH];
    } else if ([label _peer]) {
        _crb_view_measure_baseline([label _peer], &natH, &natBase);
    }
    if (natBase < 0) return -1.0;
    /* (there is as much room below the last line as above the first) */
    NSFont *font = label.font ?: [NSFont systemFontOfSize:NSFont.systemFontSize];
    CGFloat ascent = 0, descent = 0;
    _crb_font_metrics(font.familyName, font.pointSize, 0, &ascent, &descent, NULL);
    return MAX(0.0, round((double)natBase - ascent + descent));
}

int _cr_layout_ctx_row_baseline(_CRLayoutSolveCtx *ctx, NSView *view, BOOL last, uint32_t vars[2], double coeffs[2],
                                double *constant) {
    int idx = _cr_layout_ctx_find(ctx, view);
    *constant = 0.0;
    if (idx < 0) return 0;
    _CRLayoutNode *nd = &ctx->nodes[idx];
    vars[0] = nd->vT;
    vars[1] = nd->vH;
    coeffs[0] = coeffs[1] = 1.0;

    /* a picture and a bar or spinner stand on the line */
    if ([view isKindOfClass:[NSImageView class]] || [view isKindOfClass:[NSProgressIndicator class]]) return 2;
    if ([view isKindOfClass:[NSStackView class]]) {
        /* that of its first or last view in a column, in a row that of a text in it */
        NSStackView *stack = (NSStackView *)view;
        NSMutableArray<NSView *> *shown = [NSMutableArray array];
        for (NSView *v in stack.arrangedSubviews) {
            if (![stack _leavesOutHiddenView:v] || !v.isHidden) [shown addObject:v];
        }
        NSView *inner = last ? shown.lastObject : shown.firstObject;
        if (stack.orientation == NSUserInterfaceLayoutOrientationHorizontal) {
            inner = shown.firstObject;
            for (NSView *v in shown) {
                if (!_cr_layout_ctx_baseline_var(ctx, v)) continue;
                inner = v;
                break;
            }
        }
        if (inner) return _cr_layout_ctx_row_baseline(ctx, inner, last, vars, coeffs, constant);
    } else if (nd->isLeaf) {
        double fromBottom = last ? _cr_last_baseline_from_bottom(nd) : -1.0;
        if (fromBottom >= 0.0) {
            *constant = -fromBottom;
            return 2;
        }
        vars[0] = _cr_layout_ctx_baseline_var(ctx, view);
        if (vars[0]) return 1;
        vars[0] = nd->vT;
        if ([view isKindOfClass:[NSButton class]] || [view isKindOfClass:[NSSegmentedControl class]]) {
            /* (one with a picture alone: where its text would be) */
            coeffs[1] = 0.5;
            *constant = 5.0;
            return 2;
        }
    }
    /* anything else hangs from the line, or stands on the last one */
    return last ? 2 : 1;
}

/* As in AppKit a hidden view keeps its room, and its constraints go on working, but for one which a stack view arranges
   and one in a hidden row or column of a grid: those are taken out of the layout, with all that is in them */
static BOOL _cr_leaves_out(NSView *view) {
    if (!view->_hidden) return NO;
    NSView *superview = view->_superview;
    if ([superview isKindOfClass:[NSStackView class]]) return [(NSStackView *)superview _leavesOutHiddenView:view];
    if ([superview isKindOfClass:[NSGridView class]]) return [(NSGridView *)superview _leavesOutHiddenView:view];
    return NO;
}

static int _cr_ctx_add_node(_CRLayoutSolveCtx *ctx, NSView *view, int parentIdx, BOOL inContainer) {
    if (ctx->count == ctx->cap) {
        int ncap = ctx->cap ? ctx->cap * 2 : 32;
        _CRLayoutNode *nn = (_CRLayoutNode *)realloc(ctx->nodes, (size_t)ncap * sizeof(_CRLayoutNode));
        if (!nn) return -1;
        ctx->nodes = nn;
        ctx->cap = ncap;
    }
    int idx = ctx->count++;
    _CRLayoutNode *nd = &ctx->nodes[idx];
    memset(nd, 0, sizeof(*nd));
    nd->view = view;
    nd->parentIdx = parentIdx;
    nd->vL = cr_var_new(ctx->solver);
    nd->vT = cr_var_new(ctx->solver);
    nd->vW = cr_var_new(ctx->solver);
    nd->vH = cr_var_new(ctx->solver);
    nd->inContainer = inContainer;
    nd->visible = !view->_hidden;
    nd->leftOut = parentIdx >= 0 && (ctx->nodes[parentIdx].leftOut || _cr_leaves_out(view));

    /* Dimensions are always >= 0 */
    cr_term_t tw = { nd->vW, 1.0 };
    cr_term_t th = { nd->vH, 1.0 };
    cr_add_constraint(ctx->solver, &tw, 1, 0.0, CR_GE, CR_REQUIRED, NULL);
    cr_add_constraint(ctx->solver, &th, 1, 0.0, CR_GE, CR_REQUIRED, NULL);

    CRViewPeer peer = [view _peer];
    BOOL isContainer = _crb_view_hosts_subviews(peer) && !_crb_view_has_custom_layout(peer);
    BOOL isStackOrGrid = [view isKindOfClass:[NSStackView class]] || [view isKindOfClass:[NSGridView class]];
    if (isContainer && (view->_subviews.count > 0 || isStackOrGrid)) {
        nd->isLeaf = NO;
        for (NSView *sub in view->_subviews) {
            _cr_ctx_add_node(ctx, sub, idx, isStackOrGrid);
        }
    } else {
        nd->isLeaf = YES;
    }
    return idx;
}

/* Widgets have a natural size which AppKit's views of these kinds do not: a stack view gives them what is left, and
   nothing when there is nothing left */
static BOOL _cr_has_no_intrinsic_width(NSView *v) {
    if ([v isKindOfClass:[NSBox class]]) return [(NSBox *)v boxType] == NSBoxSeparator;
    if ([v isKindOfClass:[NSTextField class]]) return [(NSTextField *)v isEditable];
    if ([v isKindOfClass:[NSProgressIndicator class]]) {
        return [(NSProgressIndicator *)v style] == NSProgressIndicatorStyleBar;
    }
    if ([v isKindOfClass:[NSSlider class]]) return ![(NSSlider *)v isVertical];
    return NO;
}

static BOOL _cr_has_no_intrinsic_height(NSView *v) {
    return [v isKindOfClass:[NSSlider class]] && [(NSSlider *)v isVertical];
}

/* The sizes the widget asks for. The toolkits measure nothing for a widget which does not show, so for a hidden view
   these are the sizes which were noted (-_widgetSizeChanged). */
static void _cr_measure_widget(NSView *v, BOOL vertical, int *minimum, int *natural) {
    if (v->_hidden) {
        *minimum = vertical ? v->_hiddenMinH : v->_hiddenMinW;
        *natural = vertical ? v->_hiddenNatH : v->_hiddenNatW;
        return;
    }
    _crb_view_measure([v _peer], vertical, -1, minimum, natural);
}

/* No larger than its content. Of views which hug it equally the first one of the tree is stretched, as AppKit does it
   (macOS 27, whatever the kinds of the views are): the later ones weigh a little more within their priority. */
static void _cr_ctx_add_hugging(_CRLayoutSolveCtx *ctx, _CRLayoutNode *nd, cr_var_t size, int natural, double priority,
                                cr_cons_t *constraint) {
    double weight = 1.0 + 1e-4 * (double)(nd - ctx->nodes);
    cr_term_t term = { size, weight };
    cr_add_constraint(ctx->solver, &term, 1, -weight * natural, CR_LE, priority, constraint);
}

static void _cr_ctx_measure_leaf(_CRLayoutSolveCtx *ctx, _CRLayoutNode *nd) {
    NSView *v = nd->view;
    CRViewPeer peer = [v _peer];
    if (!peer) return;

    NSSize intrinsic = [v _layoutIntrinsicContentSize];
    BOOL hasW = (intrinsic.width != NSViewNoIntrinsicMetric && intrinsic.width >= 0.0);
    BOOL hasH = (intrinsic.height != NSViewNoIntrinsicMetric && intrinsic.height >= 0.0);
    BOOL ownW = hasW; /* the view says it, not its widget */
    int minW = hasW ? (int)ceil(intrinsic.width) : 0;
    int natW = minW;
    int minH = hasH ? (int)ceil(intrinsic.height) : 0;
    int natH = minH;

    if ([v isKindOfClass:[NSTextField class]] && [(NSTextField *)v _isDrawnLabel]) {
        /* a label of several runs is as wide as its lines, no narrower than its widest word if it wraps, and as tall
           as its lines are at the width it gets (like the toolkit's label) */
        NSTextField *label = (NSTextField *)v;
        [label _drawnMinWidth:&minW naturalWidth:&natW];
        minH = natH = [label _drawnHeightForWidth:natW];
        hasW = hasH = YES;
        if ([label _drawnLabelWraps]) nd->isWrapping = YES;
    } else if (!hasW || !hasH) {
        if ([v isKindOfClass:[NSScrollView class]] ||
            [v isKindOfClass:[NSImageView class]]) {
            /* Stretchy containers / image views have no intrinsic size */
        } else if ([v isKindOfClass:[NSSplitView class]]) {
            /* neither has a split view, but its panes need room */
            int natural = 0;
            if (!hasW) _cr_measure_widget(v, NO, &minW, &natural);
            if (!hasH) _cr_measure_widget(v, YES, &minH, &natural);
        } else if ([v isKindOfClass:[NSBox class]]) {
            if (!hasW) { hasW = YES; minW = natW = 1; }
            if (!hasH) { hasH = YES; minH = natH = 2; }
        } else if ([v isKindOfClass:[NSProgressIndicator class]]) {
            /* AppKit's sizes, whatever the widget asks for (a bar has no width of its own) */
            NSSize size = [(NSProgressIndicator *)v intrinsicContentSize];
            if (!hasW && size.width > 0) { hasW = YES; minW = natW = (int)size.width; }
            if (!hasH && size.height > 0) { hasH = YES; minH = natH = (int)size.height; }
        } else if ([v isKindOfClass:[NSSlider class]]) {
            int gMinW = 0, gNatW = 0, gMinH = 0, gNatH = 0;
            _cr_measure_widget(v, NO, &gMinW, &gNatW);
            _cr_measure_widget(v, YES, &gMinH, &gNatH);
            if ([(NSSlider *)v isVertical]) {
                if (!hasW) { hasW = YES; minW = gMinW; natW = gNatW > gMinW ? gNatW : gMinW; }
                if (!hasH) { minH = gMinH; natH = 0; }
            } else {
                if (!hasW) { minW = gMinW; natW = 0; }
                if (!hasH) { hasH = YES; minH = gMinH; natH = gNatH > gMinH ? gNatH : gMinH; }
            }
        } else if ([v isKindOfClass:[NSTabView class]]) {
            /* NSTabView enforces the minimum size of the page it shows, but stretches freely to fill
               available space (never hugging against sibling buttons/controls). The page may have text which
               wraps: how high it is at least depends on the width. */
            nd->isWrapping = !hasH;
            int gMinW = 0, gNatW = 0, gMinH = 0, gNatH = 0;
            _cr_measure_widget(v, NO, &gMinW, &gNatW);
            _cr_measure_widget(v, YES, &gMinH, &gNatH);
            if (!hasW) { minW = gMinW; natW = 0; }
            if (!hasH) { minH = gMinH; natH = 0; }
        } else if (!_crb_view_hosts_subviews(peer)) {
            int gMinW = 0, gNatW = 0, gMinH = 0, gNatH = 0;
            _cr_measure_widget(v, NO, &gMinW, &gNatW);
            _cr_measure_widget(v, YES, &gMinH, &gNatH);
            if (!hasW) {
                hasW = (gNatW > 0 || gMinW > 0);
                minW = gMinW;
                natW = gNatW > gMinW ? gNatW : gMinW;
                int textW = [v isKindOfClass:[NSTextField class]] ? [(NSTextField *)v _staticTextWidth] : -1;
                if (textW >= 0) {
                    natW = textW;
                    if (minW > natW) minW = natW;
                }
            }
            if (!hasH) {
                hasH = (gNatH > 0 || gMinH > 0);
                minH = gMinH;
                natH = gNatH > gMinH ? gNatH : gMinH;
            }
            if (_crb_view_height_depends_on_width(peer)) {
                nd->isWrapping = YES;
            }
        }
    }

    /* The solver works with alignment rects, the widget measures its frame */
    NSEdgeInsets insets = v.alignmentRectInsets;
    int insetW = (int)(insets.left + insets.right), insetH = (int)(insets.top + insets.bottom);
    minW = minW > insetW ? minW - insetW : 0;
    natW = natW > insetW ? natW - insetW : 0;
    minH = minH > insetH ? minH - insetH : 0;
    natH = natH > insetH ? natH - insetH : 0;

    if ([v->_superview isKindOfClass:[NSStackView class]]) {
        if (_cr_has_no_intrinsic_width(v)) {
            hasW = NO;
            minW = natW = 0;
        }
        if (_cr_has_no_intrinsic_height(v)) {
            hasH = NO;
            minH = natH = 0;
        }
    }

    nd->hasIntrinsicW = hasW;
    nd->hasIntrinsicH = hasH;
    nd->minW = minW;
    nd->natW = natW;
    nd->minH = minH;
    nd->natH = natH;

    double crH = (double)v->_compressionResistanceH;
    double hugH = (double)v->_huggingH;
    double crV = (double)v->_compressionResistanceV;
    double hugV = (double)v->_huggingV;
    if (crH >= CR_REQUIRED) crH = 999.0;
    if (hugH >= CR_REQUIRED) hugH = 999.0;
    if (crV >= CR_REQUIRED) crV = 999.0;
    if (hugV >= CR_REQUIRED) hugV = 999.0;

    /* A field for input has no width of its own in AppKit, only one from the toolkit here. So its hugging holds nothing
       back, whatever its priority is; the toolkit's width only decides where nothing else does (weaker than any
       priority a program can give, 1 is the least) */
    if (!ownW && [v isKindOfClass:[NSTextField class]] && _cr_has_no_intrinsic_width(v)) hugH = 0.5;

    double minPriW = _cr_minimum_priority(crH);
    /* a width which only the toolkit gives the view does not make a window larger */
    if (_cr_has_no_intrinsic_width(v) && crH >= CR_WINDOW_SIZE_PRIORITY) crH = CR_WINDOW_SIZE_PRIORITY - 1.0;

    cr_term_t tw = { nd->vW, 1.0 };
    cr_term_t th = { nd->vH, 1.0 };

    if (minW > 0) {
        cr_add_constraint(ctx->solver, &tw, 1, -(double)minW, CR_GE, minPriW, NULL);
    }
    if (hasW && natW > 0) {
        cr_add_constraint(ctx->solver, &tw, 1, -(double)natW, CR_GE, crH, NULL);
        _cr_ctx_add_hugging(ctx, nd, nd->vW, natW, hugH, NULL);
    }

    if (minH > 0) {
        cr_add_constraint(ctx->solver, &th, 1, -(double)minH, CR_GE, _cr_minimum_priority(crV), &nd->cMinH);
    }
    if (hasH && natH > 0) {
        cr_add_constraint(ctx->solver, &th, 1, -(double)natH, CR_GE, crV, &nd->cCrH);
        _cr_ctx_add_hugging(ctx, nd, nd->vH, natH, hugV, &nd->cHugH);
    }
}

static void _cr_anchor_terms(const _CRLayoutNode *nd, _CRAnchorKind kind, double scale,
                             cr_term_t *terms, int *nt) {
    switch (kind) {
        case _CRAnchorLeading:
            terms[(*nt)++] = (cr_term_t){ nd->vL, scale };
            break;
        case _CRAnchorTrailing:
            terms[(*nt)++] = (cr_term_t){ nd->vL, scale };
            terms[(*nt)++] = (cr_term_t){ nd->vW, scale };
            break;
        case _CRAnchorTop:
            terms[(*nt)++] = (cr_term_t){ nd->vT, scale };
            break;
        case _CRAnchorBottom:
            terms[(*nt)++] = (cr_term_t){ nd->vT, scale };
            terms[(*nt)++] = (cr_term_t){ nd->vH, scale };
            break;
        case _CRAnchorCenterX:
            terms[(*nt)++] = (cr_term_t){ nd->vL, scale };
            terms[(*nt)++] = (cr_term_t){ nd->vW, scale * 0.5 };
            break;
        case _CRAnchorFirstBaseline:
            if (nd->vBase) {
                terms[(*nt)++] = (cr_term_t){ nd->vBase, scale };
                break;
            }
            /* no text in this view: its centre */
            /* fallthrough */
        case _CRAnchorCenterY:
            terms[(*nt)++] = (cr_term_t){ nd->vT, scale };
            terms[(*nt)++] = (cr_term_t){ nd->vH, scale * 0.5 };
            break;
        case _CRAnchorWidth:
            terms[(*nt)++] = (cr_term_t){ nd->vW, scale };
            break;
        case _CRAnchorHeight:
            terms[(*nt)++] = (cr_term_t){ nd->vH, scale };
            break;
    }
}

static BOOL _cr_anchor_is_x(_CRAnchorKind kind) {
    return kind == _CRAnchorLeading || kind == _CRAnchorTrailing ||
           kind == _CRAnchorCenterX || kind == _CRAnchorWidth;
}

/* Of one axis: the shares of the margin before the view and of its size in a change of the superview's size. As measured
   on macOS the parts which may change keep their proportion, so each takes as much of the change as it has of what they
   are together; they take the same if that is nothing (a view which fills its superview, with margins which may grow). */
static void _cr_autoresizing_axis_shares(BOOL minMargin, BOOL sizable, BOOL maxMargin, CGFloat superSize, CGFloat origin,
                                         CGFloat size, CGFloat *originShare, CGFloat *sizeShare) {
    int parts = (minMargin ? 1 : 0) + (sizable ? 1 : 0) + (maxMargin ? 1 : 0);
    CGFloat total = (minMargin ? origin : 0.0) + (sizable ? size : 0.0) + (maxMargin ? superSize - origin - size : 0.0);
    BOOL nothing = fabs(total) < 0.001;
    *originShare = !minMargin ? 0.0 : nothing ? 1.0 / parts : origin / total;
    *sizeShare = !sizable ? 0.0 : nothing ? 1.0 / parts : size / total;
}

/* The shares of a view's x, y, width and height in a change of its superview's size, as its autoresizing mask says */
static NSRect _cr_autoresizing_shares(NSRect f, NSUInteger m, NSSize superSize) {
    NSRect k;
    _cr_autoresizing_axis_shares((m & NSViewMinXMargin) != 0, (m & NSViewWidthSizable) != 0, (m & NSViewMaxXMargin) != 0,
                                 superSize.width, f.origin.x, f.size.width, &k.origin.x, &k.size.width);
    _cr_autoresizing_axis_shares((m & NSViewMinYMargin) != 0, (m & NSViewHeightSizable) != 0, (m & NSViewMaxYMargin) != 0,
                                 superSize.height, f.origin.y, f.size.height, &k.origin.y, &k.size.height);
    return k;
}

NSRect _CRFrameAutoresized(NSRect f, NSUInteger mask, NSSize from, NSSize to) {
    NSRect k = _cr_autoresizing_shares(f, mask, from);
    CGFloat dW = to.width - from.width, dH = to.height - from.height;
    return NSMakeRect(f.origin.x + k.origin.x * dW, f.origin.y + k.origin.y * dH,
                      f.size.width + k.size.width * dW, f.size.height + k.size.height * dH);
}

static void _cr_ctx_emit_autoresizing(_CRLayoutSolveCtx *ctx, _CRLayoutNode *nd) {
    if (nd->parentIdx < 0) return;
    _CRLayoutNode *pnd = &ctx->nodes[nd->parentIdx];
    NSView *v = nd->view;
    NSView *p = pnd->view;
    NSRect f = v->_designFrame;
    if (f.size.width <= 0.0 && f.size.height <= 0.0) return;

    NSSize base = p->_designFrame.size;
    /* a superview which does not autoresize its subviews leaves their frames as they are (AppKit) */
    NSUInteger m = p.autoresizesSubviews ? v.autoresizingMask : 0;
    NSRect shares = _cr_autoresizing_shares(f, m, base);
    double kMinX = shares.origin.x, kW = shares.size.width, kMinY = shares.origin.y, kH = shares.size.height;
    f = [v alignmentRectForFrame:f];

    if (!nd->hasExplicitX) {
        /* v.L - p.L - kMinX * p.W == f.x - kMinX * base.w */
        cr_term_t tL[3] = { { nd->vL, 1.0 }, { pnd->vL, -1.0 }, { pnd->vW, -kMinX } };
        cr_add_constraint(ctx->solver, tL, kMinX != 0.0 ? 3 : 2,
                          -(f.origin.x - kMinX * base.width), CR_EQ, 995.0, NULL);

        /* v.W - kW * p.W == f.w - kW * base.w */
        cr_term_t tW[2] = { { nd->vW, 1.0 }, { pnd->vW, -kW } };
        cr_add_constraint(ctx->solver, tW, kW != 0.0 ? 2 : 1,
                          -(f.size.width - kW * base.width), CR_EQ, 995.0, NULL);
    }

    if (!nd->hasExplicitY) {
        /* v.H - kH * p.H == f.h - kH * base.h */
        cr_term_t tH[2] = { { nd->vH, 1.0 }, { pnd->vH, -kH } };
        cr_add_constraint(ctx->solver, tH, kH != 0.0 ? 2 : 1,
                          -(f.size.height - kH * base.height), CR_EQ, 995.0, NULL);

        if ([p isFlipped]) {
            /* v.T - p.T - kMinY * p.H == f.y - kMinY * base.h */
            cr_term_t tT[3] = { { nd->vT, 1.0 }, { pnd->vT, -1.0 }, { pnd->vH, -kMinY } };
            cr_add_constraint(ctx->solver, tT, kMinY != 0.0 ? 3 : 2,
                              -(f.origin.y - kMinY * base.height), CR_EQ, 995.0, NULL);
        } else {
            /* Non-flipped: top = p.T + p.H - (y + h)
               => v.T - p.T - (1 - kMinY - kH) * p.H == -(f.y + f.h) + (kMinY + kH) * base.h */
            double kTop = 1.0 - kMinY - kH;
            double cTop = -(f.origin.y + f.size.height) + (kMinY + kH) * base.height;
            cr_term_t tT[3] = { { nd->vT, 1.0 }, { pnd->vT, -1.0 }, { pnd->vH, -kTop } };
            cr_add_constraint(ctx->solver, tT, fabs(kTop) > 1e-9 ? 3 : 2,
                              -cTop, CR_EQ, 995.0, NULL);
        }
    }
}

/* The size of the frame of a view which is laid out by constraints and has only a frame (translatesAutoresizingMask
   still YES): AppKit translates the frame into constraints, so a scroll view made with initWithFrame: in a stack view
   is as big as its frame, not zero. Only an axis on which the view has no size of its own: an intrinsic size or a
   width / height constraint rules. The frame size is a minimum which resists compression with the priority of the
   view, and no maximum: a stack which has room to spare still gives it to a view with no size of its own (a scroll
   view), as it did before, and the constraints of the stack and of the program win. Used for a view in a stack or grid, and for one with a constraint on its position only (the rest of
   the views of a plain superview get their position and size from the autoresizing mask above). */
static void _cr_ctx_emit_frame_size(_CRLayoutSolveCtx *ctx, _CRLayoutNode *nd) {
    NSView *v = nd->view;
    NSSize s = [v alignmentRectForFrame:v->_designFrame].size;
    double crH = MIN((double)v->_compressionResistanceH, 999.0);
    double crV = MIN((double)v->_compressionResistanceV, 999.0);
    if (s.width > 0.0 && !nd->hasIntrinsicW && !nd->hasExplicitW) {
        cr_term_t t = { nd->vW, 1.0 };
        cr_add_constraint(ctx->solver, &t, 1, -(double)s.width, CR_GE, crH, NULL);
    }
    if (s.height > 0.0 && !nd->hasIntrinsicH && !nd->hasExplicitH) {
        cr_term_t t = { nd->vH, 1.0 };
        cr_add_constraint(ctx->solver, &t, 1, -(double)s.height, CR_GE, crV, NULL);
    }
}

static void _cr_ctx_update_wrapping_leaves(_CRLayoutSolveCtx *ctx) {
    for (int i = 0; i < ctx->count; i++) {
        _CRLayoutNode *nd = &ctx->nodes[i];
        if (!nd->isWrapping || nd->leftOut) continue;
        CRViewPeer peer = [nd->view _peer];
        if (!peer) continue;
        /* (the toolkits measure nothing for a hidden widget: see _cr_note_hidden_sizes) */
        BOOL drawn = [nd->view isKindOfClass:[NSTextField class]] && [(NSTextField *)nd->view _isDrawnLabel];
        if (!nd->visible && !drawn) continue;

        int solvedW = (int)floor(cr_var_value(ctx->solver, nd->vW) + 0.5);
        if (solvedW <= 0) continue;
        NSEdgeInsets insets = nd->view.alignmentRectInsets;
        int measureW = (solvedW > nd->minW ? solvedW : nd->minW) + (int)(insets.left + insets.right);
        int minH2 = 0, natH2 = 0;
        if (drawn) {
            minH2 = natH2 = [(NSTextField *)nd->view _drawnHeightForWidth:measureW];
        } else {
            _crb_view_measure(peer, YES, measureW, &minH2, &natH2);
        }
        int h2 = natH2 > 0 ? natH2 : minH2;
        if ([nd->view isKindOfClass:[NSTabView class]]) {
            /* (a least height only, see _cr_ctx_measure_leaf; of the frame, the solver has the alignment rect) */
            minH2 -= (int)(insets.top + insets.bottom);
            h2 = 0;
        }
        if (h2 == nd->natH && minH2 == nd->minH) continue;

        if (nd->cMinH) { cr_remove_constraint(ctx->solver, nd->cMinH); nd->cMinH = 0; }
        if (nd->cCrH)  { cr_remove_constraint(ctx->solver, nd->cCrH);  nd->cCrH = 0; }
        if (nd->cHugH) { cr_remove_constraint(ctx->solver, nd->cHugH); nd->cHugH = 0; }

        nd->minH = minH2;
        nd->natH = h2;
        double crV = (double)nd->view->_compressionResistanceV;
        double hugV = (double)nd->view->_huggingV;
        if (crV >= CR_REQUIRED) crV = 999.0;
        if (hugV >= CR_REQUIRED) hugV = 999.0;

        cr_term_t th = { nd->vH, 1.0 };
        if (minH2 > 0) {
            cr_add_constraint(ctx->solver, &th, 1, -(double)minH2, CR_GE, _cr_minimum_priority(crV), &nd->cMinH);
        }
        if (h2 > 0) {
            cr_add_constraint(ctx->solver, &th, 1, -(double)h2, CR_GE, crV, &nd->cCrH);
            _cr_ctx_add_hugging(ctx, nd, nd->vH, h2, hugV, &nd->cHugH);
        }
    }
}

static BOOL _cr_is_descendant(NSView *candidate, NSView *ancestor) {
    if (!candidate || !ancestor) return NO;
    for (NSView *p = candidate->_superview; p; p = p->_superview) {
        if (p == ancestor) return YES;
    }
    return NO;
}

static unsigned long g_solves;

unsigned long _CRViewLayoutSolveCount(void) { return g_solves; }

static void _cr_ctx_build(_CRLayoutSolveCtx *ctx, NSView *root, BOOL isMeasure) {
    g_solves++;
    memset(ctx, 0, sizeof(*ctx));
    ctx->solver = cr_solver_new();
    ctx->isMeasure = isMeasure;
    _cr_ctx_add_node(ctx, root, -1, NO);

    /* Root origin is always (0, 0) */
    cr_term_t tL0 = { ctx->nodes[0].vL, 1.0 };
    cr_term_t tT0 = { ctx->nodes[0].vT, 1.0 };
    cr_add_constraint(ctx->solver, &tL0, 1, 0.0, CR_EQ, CR_REQUIRED, NULL);
    cr_add_constraint(ctx->solver, &tT0, 1, 0.0, CR_EQ, CR_REQUIRED, NULL);

    /* 1. Leaf intrinsic sizes (hugging + compression resistance) */
    for (int i = 0; i < ctx->count; i++) {
        if (ctx->nodes[i].isLeaf && !ctx->nodes[i].leftOut) {
            _cr_ctx_measure_leaf(ctx, &ctx->nodes[i]);
        }
    }

    /* 2. All active NSLayoutConstraints anywhere in the tree (supports cross-hierarchy constraints!) */
    for (int i = 0; i < ctx->count; i++) {
        NSView *owner = ctx->nodes[i].view;
        if (!owner->_layoutConstraints) continue;
        for (NSLayoutConstraint *c in owner->_layoutConstraints) {
            if (!c || !c->_active) continue;
            NSView *v1 = c->_firstView;
            if (!v1) continue;
            int idx1 = _cr_layout_ctx_find(ctx, v1);
            if (idx1 < 0) continue;

            int idx2 = -1;
            if (c->_hasSecond) {
                NSView *v2 = c->_secondView;
                if (!v2) continue;
                idx2 = _cr_layout_ctx_find(ctx, v2);
                if (idx2 < 0) continue;
            }

            cr_term_t terms[8];
            int nt = 0;
            if (c->_firstKind == _CRAnchorFirstBaseline) _cr_layout_ctx_baseline_var(ctx, v1);
            if (idx2 >= 0 && c->_secondKind == _CRAnchorFirstBaseline) {
                _cr_layout_ctx_baseline_var(ctx, ctx->nodes[idx2].view);
            }
            _cr_anchor_terms(&ctx->nodes[idx1], c->_firstKind, 1.0, terms, &nt);
            if (idx2 >= 0) {
                double m = c->_multiplier != 0.0 ? (double)c->_multiplier : 1.0;
                _cr_anchor_terms(&ctx->nodes[idx2], c->_secondKind, -m, terms, &nt);
            }
            cr_rel_t rel = c->_relation < 0 ? CR_LE : (c->_relation > 0 ? CR_GE : CR_EQ);
            double pri = (double)c.priority;
            if (pri <= 0.0) pri = CR_REQUIRED;

            if (cr_add_constraint(ctx->solver, terms, nt, -(double)c->_constant, rel, pri, NULL) != 0 &&
                pri >= CR_REQUIRED) {
                /* Graceful fallback if two required constraints conflict: relax to 999 */
                cr_add_constraint(ctx->solver, terms, nt, -(double)c->_constant, rel, 999.0, NULL);
            }

            /* Only mark a view as explicitly constrained on X/Y when the other anchor is NOT a
               descendant of it (a child pinning to its parent does not position the parent in its superview). */
            if (idx2 < 0 || !_cr_is_descendant(ctx->nodes[idx2].view, v1)) {
                if (_cr_anchor_is_x(c->_firstKind)) ctx->nodes[idx1].hasExplicitX = YES;
                else ctx->nodes[idx1].hasExplicitY = YES;
            }
            if (idx2 >= 0 && !_cr_is_descendant(v1, ctx->nodes[idx2].view)) {
                if (_cr_anchor_is_x(c->_secondKind)) ctx->nodes[idx2].hasExplicitX = YES;
                else ctx->nodes[idx2].hasExplicitY = YES;
            }
            /* the size itself, whatever it is tied to */
            if (c->_firstKind == _CRAnchorWidth) ctx->nodes[idx1].hasExplicitW = YES;
            if (c->_firstKind == _CRAnchorHeight) ctx->nodes[idx1].hasExplicitH = YES;
            if (idx2 >= 0 && c->_secondKind == _CRAnchorWidth) ctx->nodes[idx2].hasExplicitW = YES;
            if (idx2 >= 0 && c->_secondKind == _CRAnchorHeight) ctx->nodes[idx2].hasExplicitH = YES;
        }
    }

    /* 3. Container-generated constraints (NSStackView, NSGridView) */
    for (int i = 0; i < ctx->count; i++) {
        if (!ctx->nodes[i].isLeaf) {
            [ctx->nodes[i].view _emitContainerConstraintsIntoSolver:ctx];
        }
    }

    /* 4. Autoresizing mask translation (during allocation) + weak origin tie-breakers */
    for (int i = 1; i < ctx->count; i++) {
        _CRLayoutNode *nd = &ctx->nodes[i];
        if (!isMeasure && nd->view.translatesAutoresizingMaskIntoConstraints && !nd->inContainer) {
            _cr_ctx_emit_autoresizing(ctx, nd);
        }
        if (nd->view.translatesAutoresizingMaskIntoConstraints &&
            (nd->inContainer || nd->hasExplicitX || nd->hasExplicitY)) {
            _cr_ctx_emit_frame_size(ctx, nd);
        }
        /* (weaker than any priority a program can give, 1 the least, and than the sizes a stack view's views ask for,
           see NSStackView.m) */
        _CRLayoutNode *pnd = &ctx->nodes[nd->parentIdx];
        cr_term_t tieL[2] = { { nd->vL, 1.0 }, { pnd->vL, -1.0 } };
        cr_term_t tieT[2] = { { nd->vT, 1.0 }, { pnd->vT, -1.0 } };
        cr_add_constraint(ctx->solver, tieL, 2, 0.0, CR_EQ, 0.1, NULL);
        cr_add_constraint(ctx->solver, tieT, 2, 0.0, CR_EQ, 0.1, NULL);
    }
}

static void _cr_ctx_free(_CRLayoutSolveCtx *ctx) {
    cr_solver_free(ctx->solver);
    free(ctx->nodes);
}

static BOOL _cr_node_is_al_managed(const _CRLayoutNode *nd) {
    return !nd->view.translatesAutoresizingMaskIntoConstraints || nd->inContainer ||
           nd->hasExplicitX || nd->hasExplicitY;
}

/* The least size is where the constraints stop a pull to nothing of the priority `pull` */
static void _cr_al_measure_tree(NSView *root, BOOL vertical, int for_size, double pull, int *outMin, int *outNat) {
    _CRLayoutSolveCtx ctx;
    _cr_ctx_build(&ctx, root, YES);

    cr_var_t rootW = ctx.nodes[0].vW;
    cr_var_t rootH = ctx.nodes[0].vH;
    cr_term_t tw = { rootW, 1.0 };
    cr_term_t th = { rootH, 1.0 };

    if (!vertical) {
        cr_cons_t cMin = 0;
        cr_add_constraint(ctx.solver, &tw, 1, 0.0, CR_EQ, pull, &cMin);
        double minW = cr_var_value(ctx.solver, rootW);
        for (int i = 1; i < ctx.count; i++) {
            _CRLayoutNode *nd = &ctx.nodes[i];
            if (nd->leftOut || !_cr_node_is_al_managed(nd)) continue;
            double r = cr_var_value(ctx.solver, nd->vL) + cr_var_value(ctx.solver, nd->vW);
            if (r > minW) minW = r;
        }
        cr_remove_constraint(ctx.solver, cMin);

        cr_add_constraint(ctx.solver, &tw, 1, 0.0, CR_EQ, 50.0, NULL);
        double natW = cr_var_value(ctx.solver, rootW);
        for (int i = 1; i < ctx.count; i++) {
            _CRLayoutNode *nd = &ctx.nodes[i];
            if (nd->leftOut || !_cr_node_is_al_managed(nd)) continue;
            double r = cr_var_value(ctx.solver, nd->vL) + cr_var_value(ctx.solver, nd->vW);
            if (r > natW) natW = r;
        }
        if (natW < minW) natW = minW;
        *outMin = (int)ceil(minW - 1e-4);
        *outNat = (int)ceil(natW - 1e-4);
    } else {
        if (for_size > 0) {
            cr_add_constraint(ctx.solver, &tw, 1, -(double)for_size, CR_EQ, 999.0, NULL);
        } else {
            cr_add_constraint(ctx.solver, &tw, 1, 0.0, CR_EQ, 50.0, NULL);
        }

        cr_cons_t cNatH = 0;
        cr_add_constraint(ctx.solver, &th, 1, 0.0, CR_EQ, 50.0, &cNatH);
        _cr_ctx_update_wrapping_leaves(&ctx);

        double natH = cr_var_value(ctx.solver, rootH);
        for (int i = 1; i < ctx.count; i++) {
            _CRLayoutNode *nd = &ctx.nodes[i];
            if (nd->leftOut || !_cr_node_is_al_managed(nd)) continue;
            double b = cr_var_value(ctx.solver, nd->vT) + cr_var_value(ctx.solver, nd->vH);
            if (b > natH) natH = b;
        }

        cr_remove_constraint(ctx.solver, cNatH);
        cr_add_constraint(ctx.solver, &th, 1, 0.0, CR_EQ, pull, NULL);
        double minH = cr_var_value(ctx.solver, rootH);
        for (int i = 1; i < ctx.count; i++) {
            _CRLayoutNode *nd = &ctx.nodes[i];
            if (nd->leftOut || !_cr_node_is_al_managed(nd)) continue;
            double b = cr_var_value(ctx.solver, nd->vT) + cr_var_value(ctx.solver, nd->vH);
            if (b > minH) minH = b;
        }

        if (natH < minH) natH = minH;
        *outMin = (int)ceil(minH - 1e-4);
        *outNat = (int)ceil(natH - 1e-4);
    }

    _cr_ctx_free(&ctx);
}

/* --- Views which override -setFrame:, -setFrameSize: or -setFrameOrigin: ---
   AppKit's layout gives every view its frame with -setFrame:, which calls the origin's method and then the size's, when
   it is another one than the view has (measured: for constraints, masks, split views and the rows of a table). Here that
   is done for a view whose class overrides one of the three; for the others the frame is just stored. */

static BOOL _cr_same_method(Class class, Class base, SEL selector) {
    return class_getMethodImplementation(class, selector) == class_getMethodImplementation(base, selector);
}

/* (-class: observing a key of the view gives it a class of its own, which is not the program's) */
static BOOL _cr_overrides_set_frame(NSView *view) {
    Class class = [view class], base = [NSView class];
    if (class == base) return NO;
    if (!_cr_same_method(class, base, @selector(setFrame:)) ||
        !_cr_same_method(class, base, @selector(setFrameOrigin:))) {
        return YES;
    }
    if (_cr_same_method(class, base, @selector(setFrameSize:))) return NO;
    /* (a table overrides it for the widths of its rows, which it keeps by itself in the layout) */
    return ![view isKindOfClass:[NSTableView class]] ||
           !_cr_same_method(class, [NSTableView class], @selector(setFrameSize:));
}

/* Something asked for a layout while an override of -setFrame: was running (_CRViewLayoutAsked) */
static BOOL g_askedInSetFrame;

void _CRViewLayoutAsked(void) { g_askedInSetFrame = YES; }

/* Before the widget has its place, so the frame is ahead of it. The override may leave the view another frame. What it
   does to other views, such as a new frame for a subview, asks for a layout inside of this one, which a toolkit may
   lose: it is asked for once more afterwards. (Not when the view has the frame it had: an override which always changes
   the frame would never come to rest.) */
static void _cr_give_frame(NSView *view, NSRect frame) {
    NSRect old = view->_frame;
    if (NSEqualRects(frame, old)) return;
    BOOL askedBefore = g_askedInSetFrame;
    g_askedInSetFrame = NO;
    view->_sizeAheadOfPeer = YES;
    view->_originAheadOfPeer = YES;
    view->_frameFromLayout = YES;
    [view setFrame:frame];
    view->_frameFromLayout = NO;
    if (g_askedInSetFrame && !NSEqualRects(view->_frame, old)) {
        __weak NSView *asking = view;
        dispatch_async(dispatch_get_main_queue(), ^{ [asking _invalidateAutoLayout]; });
    }
    g_askedInSetFrame = askedBefore;
}

/* The views get their frames now (-_layoutFramesBelow), their widgets with the next layout of the toolkit */
static BOOL g_framesOnly;

/* Places the view's widget (from the top left of the superview's), as large as the frame which the view has now */
static void _cr_place_peer(NSView *view, CGFloat x, CGFloat y) {
    CRViewPeer peer = [view _peer];
    if (!peer) return;
    NSSize size = view->_frame.size;
    if (g_framesOnly) return; /* (_cr_give_frame has noted that the frame is ahead) */
    view->_sizeAheadOfPeer = NO;
    view->_originAheadOfPeer = NO;
    _crb_view_place(peer, (int)x, (int)y, MAX((int)size.width, 1), MAX((int)size.height, 1));
}

/* As in AppKit a hidden view has the frame which its constraints or its mask give it, and so have the views in it. Their
   widgets are left alone: the toolkit places none which does not show. */
static void _cr_al_note_hidden_frame(NSView *view, NSView *parent) {
    if (!view->_hasSolvedLayout) return;
    NSRect old = view->_frame;
    int y = view->_solvedY;
    if (!parent.isFlipped) y = (int)parent->_frame.size.height - view->_solvedY - view->_solvedH;
    NSRect frame = NSMakeRect((CGFloat)view->_solvedX, (CGFloat)y, (CGFloat)view->_solvedW, (CGFloat)view->_solvedH);
    if (_cr_overrides_set_frame(view)) {
        _cr_give_frame(view, frame);
    } else {
        view->_frame = frame;
        [view _postFrameChangeFrom:old];
    }
    view->_sizeAheadOfPeer = YES;
    CRViewPeer peer = [view _peer];
    if (!_crb_view_hosts_subviews(peer) || _crb_view_has_custom_layout(peer)) return;
    for (NSView *sub in [view->_subviews copy]) {
        _cr_al_note_hidden_frame(sub, view);
    }
}

static void _cr_al_allocate_solved_children(NSView *parent) {
    if (!parent || !parent->_subviews) return;
    BOOL flipped = parent.isFlipped;
    for (NSView *sub in parent->_subviews) {
        if (sub->_hidden) {
            _cr_al_note_hidden_frame(sub, parent);
            continue;
        }
        if (sub->_hasSolvedLayout && _cr_overrides_set_frame(sub)) {
            CGFloat height = parent->_frame.size.height;
            CGFloat y = flipped ? sub->_solvedY : height - sub->_solvedY - sub->_solvedH;
            _cr_give_frame(sub, NSMakeRect(sub->_solvedX, y, sub->_solvedW, sub->_solvedH));
            NSRect now = sub->_frame; /* (the override may have made it another one) */
            _cr_place_peer(sub, now.origin.x, flipped ? now.origin.y : height - NSMaxY(now));
        } else if (sub->_hasSolvedLayout) {
            NSRect old = sub->_frame;
            [sub _placeInParentX:sub->_solvedX y:sub->_solvedY width:sub->_solvedW height:sub->_solvedH];
            /* the widget is placed from the top left; the frame is in the superview's coordinates */
            if (!flipped) sub->_frame.origin.y = parent->_frame.size.height - sub->_solvedY - sub->_solvedH;
            [sub _postFrameChangeFrom:old];
        }
    }
}

/* Adds the sizes which the views left out of the layout have of their own to a system which is solved without them.
   Returns NO if there is none. */
static BOOL _cr_ctx_measure_left_out(_CRLayoutSolveCtx *ctx) {
    BOOL any = NO;
    for (int i = 1; i < ctx->count; i++) {
        _CRLayoutNode *nd = &ctx->nodes[i];
        if (!nd->leftOut || !nd->isLeaf || (nd->hasExplicitW && nd->hasExplicitH)) continue;
        NSSize design = nd->view->_designFrame.size;
        if (!_cr_node_is_al_managed(nd) && (design.width > 0.0 || design.height > 0.0)) continue; /* its frame says it */
        _cr_ctx_measure_leaf(ctx, nd);
        any = YES;
    }
    return any;
}

/* The size of a hidden view is noted again when it was noted before the view had a place (a toolkit may measure a widget
   differently then), and that of one which wraps its text when it gets another width than it was noted at: after this
   pass, for the widget has to show to be measured */
static void _cr_note_hidden_sizes(_CRLayoutSolveCtx *ctx) {
    for (int i = 1; i < ctx->count; i++) {
        _CRLayoutNode *nd = &ctx->nodes[i];
        NSView *view = nd->view;
        if (!nd->isLeaf || nd->visible || nd->leftOut) continue;
        if (view->_hiddenWidth > 0 && (!nd->isWrapping || view->_solvedW == view->_hiddenWidth)) continue;
        view->_hiddenWidth = view->_solvedW;
        __weak NSView *noted = view;
        dispatch_async(dispatch_get_main_queue(), ^{ [noted _widgetSizeChanged]; });
    }
}

/* Stores the solved frames, relative to the superview, on the views: on every one, or on those which are left out of
   the layout */
static void _cr_ctx_store_frames(_CRLayoutSolveCtx *ctx, BOOL leftOutOnly) {
    for (int i = 1; i < ctx->count; i++) {
        _CRLayoutNode *nd = &ctx->nodes[i];
        _CRLayoutNode *pnd = &ctx->nodes[nd->parentIdx];
        if (leftOutOnly && !nd->leftOut) continue;
        NSView *v = nd->view;
        /* from the alignment rects to the frames */
        NSEdgeInsets insets = v.alignmentRectInsets;
        NSEdgeInsets parentInsets = nd->parentIdx > 0 ? pnd->view.alignmentRectInsets : NSEdgeInsetsMake(0, 0, 0, 0);
        double px = cr_var_value(ctx->solver, pnd->vL) - parentInsets.left;
        double py = cr_var_value(ctx->solver, pnd->vT) - parentInsets.top;
        double x = cr_var_value(ctx->solver, nd->vL) - insets.left - px;
        /* a view which nothing places, not even a frame, stays at the origin */
        if (!_cr_node_is_al_managed(nd) && v->_designFrame.size.width <= 0.0 && v->_designFrame.size.height <= 0.0) {
            x += insets.left;
        }
        double y = cr_var_value(ctx->solver, nd->vT) - insets.top - py;
        double w = cr_var_value(ctx->solver, nd->vW) + insets.left + insets.right;
        double h = cr_var_value(ctx->solver, nd->vH) + insets.top + insets.bottom;

        v->_solvedX = (int)floor(x + 0.5);
        v->_solvedY = (int)floor(y + 0.5);
        v->_solvedW = (int)floor(w + 0.5);
        v->_solvedH = (int)floor(h + 0.5);
        if (v->_solvedW < 1) v->_solvedW = 1;
        if (v->_solvedH < 1) v->_solvedH = 1;
        v->_hasSolvedLayout = YES;

        if (getenv("APEKITTEN_DEBUG_LAYOUT")) {
            fprintf(stderr, "[cassowary] %s -> (%d,%d %dx%d) parent=%s\n",
                    class_getName(object_getClass(v)),
                    v->_solvedX, v->_solvedY, v->_solvedW, v->_solvedH,
                    class_getName(object_getClass(pnd->view)));
        }
    }
}

static void _cr_al_allocate_tree(NSView *root, int W, int H) {
    if (!root || root->_subviews.count == 0) return;

    _CRLayoutSolveCtx ctx;
    _cr_ctx_build(&ctx, root, NO);

    cr_term_t tw = { ctx.nodes[0].vW, 1.0 };
    cr_term_t th = { ctx.nodes[0].vH, 1.0 };
    if (cr_add_constraint(ctx.solver, &tw, 1, -(double)W, CR_EQ, CR_REQUIRED, NULL) != 0) {
        cr_add_constraint(ctx.solver, &tw, 1, -(double)W, CR_EQ, 999.0, NULL);
    }
    if (cr_add_constraint(ctx.solver, &th, 1, -(double)H, CR_EQ, CR_REQUIRED, NULL) != 0) {
        cr_add_constraint(ctx.solver, &th, 1, -(double)H, CR_EQ, 999.0, NULL);
    }

    _cr_ctx_update_wrapping_leaves(&ctx);

    _cr_ctx_store_frames(&ctx, NO);
    if (_cr_ctx_measure_left_out(&ctx)) _cr_ctx_store_frames(&ctx, YES);
    _cr_note_hidden_sizes(&ctx);

    _cr_ctx_free(&ctx);

    /* Allocate direct children of root; nested containers allocate their own from _solved* */
    _cr_al_allocate_solved_children(root);
}

/* --- What the backend's measure and allocate callbacks call --- */

BOOL _CRViewLayoutDependsOnWidth(NSView *view, CRViewPeer peer) {
    if (_crb_view_has_custom_layout(peer) || !_cr_peer_is_al_root(peer)) return NO;
    return view->_subviews.count > 0 || view->_layoutConstraints.count > 0;
}

/* The table of a scroll view which shows the table's header: scrolled content too, though not directly in the area */
static BOOL _cr_is_held_table(NSView *view) {
    NSView *sv = view->_superview;
    return [sv isKindOfClass:[NSScrollView class]] && [(NSScrollView *)sv _holdsTable:view];
}

void _CRViewLayoutMeasure(NSView *view, CRViewPeer peer, BOOL vertical, int forSize, int *minimum, int *natural) {
    *minimum = 0;
    *natural = 0;
    if (_CRWindowCutsContent(view, &(NSSize){ 0 })) return;
    BOOL fits = NO, scrolls = NO; /* of a document view: has its own size on this axis; can be scrolled along it */
    BOOL document = _crb_view_is_scrolled_content(peer);
    if ((document || _cr_is_held_table(view)) && [view->_superview isKindOfClass:[NSScrollView class]]) {
        document = YES;
        NSScrollView *sv = (NSScrollView *)view->_superview;
        CGFloat size = 0.0;
        scrolls = vertical || [sv _documentScrollsSideways];
        if ([sv _documentSize:&size vertical:vertical]) {
            /* its frame says it (the scrolled area takes the minimum; one which cannot scroll must not push) */
            *natural = (int)ceil(size);
            *minimum = scrolls ? *natural : 0;
            return;
        }
        fits = [sv _documentFitsVertical:vertical];
    }
    if (_crb_view_has_custom_layout(peer)) {
        [view _measureOwnLayoutVertical:vertical minimum:minimum natural:natural];
        return;
    }
    if (!_cr_peer_is_al_root(peer)) return;

    if (view->_subviews.count == 0 && view->_layoutConstraints.count == 0) {
        NSSize intrinsic = [view _layoutIntrinsicContentSize];
        if (!vertical && intrinsic.width > 0.0) {
            *minimum = *natural = (int)ceil(intrinsic.width);
        } else if (vertical && intrinsic.height > 0.0) {
            *minimum = *natural = (int)ceil(intrinsic.height);
        }
        return;
    }

    int minSz = 0, natSz = 0;
    /* (what is scrolled has no window to make larger: text gives way to the width of the scrolled area) */
    double pull = document ? 850.0 : CR_WINDOW_SIZE_PRIORITY;
    _cr_al_measure_tree(view, vertical, forSize, pull, &minSz, &natSz);
    if (minSz < 0) minSz = 0;
    if (natSz < minSz) natSz = minSz;

    /* What a scroll view scrolls: without horizontal scrolling, report minimum as natural width so
       the scrolled area sizes the document to the visible width and wraps content instead of clipping. */
    if (document) {
        if (fits && !vertical) {
            if (scrolls) minSz = natSz;
        } else if (!vertical) {
            NSScrollView *sv = view.enclosingScrollView;
            if (!sv || !sv.hasHorizontalScroller) {
                natSz = minSz;
            }
        } else {
            /* Vertical: minimum == natural so the scrollbar covers all content. */
            minSz = natSz;
        }
    }

    *minimum = minSz;
    *natural = natSz;
}

void _CRViewLayoutAllocate(NSView *view, CRViewPeer peer, int width, int height) {
    [view _noteAllocatedWidth:width height:height];
    NSSize least;
    if (_CRWindowCutsContent(view, &least)) {
        width = MAX(width, (int)least.width);
        height = MAX(height, (int)least.height);
    }
    if (_crb_view_has_custom_layout(peer)) {
        [view _layoutSubviewsWidth:width height:height];
    } else if (_cr_peer_is_al_root(peer)) {
        _cr_al_allocate_tree(view, width, height);
    } else {
        _cr_al_allocate_solved_children(view);
    }
}

/* --- NSView: sizes and priorities --- */

@implementation NSView (NSConstraintBasedLayout)

- (NSEdgeInsets)alignmentRectInsets {
    return NSEdgeInsetsMake(0, 0, 0, 0);
}

- (NSRect)alignmentRectForFrame:(NSRect)frame {
    NSEdgeInsets i = self.alignmentRectInsets;
    return NSMakeRect(frame.origin.x + i.left, frame.origin.y + i.bottom, frame.size.width - i.left - i.right,
                      frame.size.height - i.top - i.bottom);
}

- (NSRect)frameForAlignmentRect:(NSRect)rect {
    NSEdgeInsets i = self.alignmentRectInsets;
    return NSMakeRect(rect.origin.x - i.left, rect.origin.y - i.bottom, rect.size.width + i.left + i.right,
                      rect.size.height + i.top + i.bottom);
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

/* The size which the constraints of the view and of the views in it give, solved with the view as the root: also for a
   view inside another one, which the toolkit's measure leaves to the outermost (as AppKit: a grid in a view with
   margins in a view with margins, macOS 27) */
- (NSSize)fittingSize {
    CRViewPeer peer = [self _peer];
    if (_crb_view_hosts_subviews(peer) && !_crb_view_has_custom_layout(peer) &&
        (_subviews.count > 0 || _layoutConstraints.count > 0)) {
        int minW = 0, natW = 0, minH = 0, natH = 0;
        _cr_al_measure_tree(self, NO, -1, CR_WINDOW_SIZE_PRIORITY, &minW, &natW);
        _cr_al_measure_tree(self, YES, natW > 0 ? natW : -1, CR_WINDOW_SIZE_PRIORITY, &minH, &natH);
        return NSMakeSize((CGFloat)(natW > 0 ? natW : 0), (CGFloat)(natH > 0 ? natH : 0));
    }
    int w = 0, h = 0;
    [self _preferredAutoLayoutSizeWidth:&w height:&h];
    return NSMakeSize((CGFloat)w, (CGFloat)h);
}

- (void)setContentHuggingPriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    if (orientation == NSLayoutConstraintOrientationHorizontal) {
        _huggingH = priority;
    } else {
        _huggingV = priority;
    }
    [self _invalidateAutoLayout];
}

- (void)setContentCompressionResistancePriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    if (orientation == NSLayoutConstraintOrientationHorizontal) {
        _compressionResistanceH = priority;
    } else {
        _compressionResistanceV = priority;
    }
    [self _invalidateAutoLayout];
}

- (NSLayoutPriority)contentHuggingPriorityForOrientation:(NSLayoutConstraintOrientation)orientation {
    return orientation == NSLayoutConstraintOrientationHorizontal ? _huggingH : _huggingV;
}

- (NSLayoutPriority)contentCompressionResistancePriorityForOrientation:(NSLayoutConstraintOrientation)orientation {
    return orientation == NSLayoutConstraintOrientationHorizontal ? _compressionResistanceH : _compressionResistanceV;
}

- (void)invalidateIntrinsicContentSize {
    /* the size the view asks for is read again */
    if ([self _peer]) [self _syncSizeConstraints];
    [self _invalidateAutoLayout];
}

@end

/* --- The intrinsic size of the built-in controls ---

   AppKit reports a control's natural size from -intrinsicContentSize, and NSViewNoIntrinsicMetric along the axis where it
   takes the size it gets (measured on macOS 27: a push button 42.5 x 24, a horizontal slider -1 x 16, a field -1 x 24, a
   bar -1 x 20, a separator -1 x 1, an empty image view 0 x 0). The size is the natural size of the widget here. Layout
   does not use it: it asks the widget itself, with its least and natural sizes (_cr_ctx_measure_leaf), unless a
   subclass gives an -intrinsicContentSize of its own. */

NSSize _CRWidgetIntrinsicSize(NSView *view, BOOL noWidth, BOOL noHeight) {
    int minW = 0, minH = 0, natW = 0, natH = 0;
    CRViewPeer peer = [view _peer];
    if (peer) {
        /* (as layout measures a widget: the width, then the height at that width) */
        _crb_view_measure(peer, NO, -1, &minW, &natW);
        if (natW < minW) natW = minW;
        _crb_view_measure(peer, YES, natW > 0 ? natW : -1, &minH, &natH);
    }
    CGFloat w = natW > minW ? natW : minW, h = natH > minH ? natH : minH;
    return NSMakeSize(noWidth ? NSViewNoIntrinsicMetric : w, noHeight ? NSViewNoIntrinsicMetric : h);
}

/* What layout uses for a built-in control of the class `builtin`: nothing (it measures the widget), unless the view's
   class gives an -intrinsicContentSize of its own */
NSSize _CRBuiltinLayoutIntrinsicSize(NSView *view, Class builtin) {
    SEL sel = @selector(intrinsicContentSize);
    if (class_getMethodImplementation(object_getClass(view), sel) != class_getMethodImplementation(builtin, sel)) {
        return [view intrinsicContentSize];
    }
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

#define CR_BUILTIN_LAYOUT_INTRINSIC(cls) \
    - (NSSize)_layoutIntrinsicContentSize { return _CRBuiltinLayoutIntrinsicSize(self, [cls class]); }

@implementation NSButton (CRIntrinsicSize)
- (NSSize)intrinsicContentSize { return _CRWidgetIntrinsicSize(self, NO, NO); }
CR_BUILTIN_LAYOUT_INTRINSIC(NSButton)
@end

@implementation NSPopUpButton (CRIntrinsicSize)
- (NSSize)intrinsicContentSize { return _CRWidgetIntrinsicSize(self, NO, NO); }
CR_BUILTIN_LAYOUT_INTRINSIC(NSPopUpButton)
@end

@implementation NSSegmentedControl (CRIntrinsicSize)
- (NSSize)intrinsicContentSize { return _CRWidgetIntrinsicSize(self, NO, NO); }
CR_BUILTIN_LAYOUT_INTRINSIC(NSSegmentedControl)
@end

@implementation NSColorWell (CRIntrinsicSize)
- (NSSize)intrinsicContentSize { return _CRWidgetIntrinsicSize(self, NO, NO); }
CR_BUILTIN_LAYOUT_INTRINSIC(NSColorWell)
@end

/* a slider has the size of its knob's track across, none along it */
@implementation NSSlider (CRIntrinsicSize)
- (NSSize)intrinsicContentSize {
    BOOL vertical = self.isVertical;
    return _CRWidgetIntrinsicSize(self, !vertical, vertical);
}
CR_BUILTIN_LAYOUT_INTRINSIC(NSSlider)
@end

/* a bar has a height, a spinner both sizes: AppKit's (measured on macOS 27), as layout gives them */
@implementation NSProgressIndicator (CRIntrinsicSize)
- (NSSize)intrinsicContentSize {
    NSUInteger size = self.controlSize;
    BOOL small = size == NSControlSizeSmall, mini = size == NSControlSizeMini;
    if (self.style == NSProgressIndicatorStyleBar) return NSMakeSize(NSViewNoIntrinsicMetric, small || mini ? 12 : 20);
    CGFloat side = mini ? 10 : small ? 16 : 32;
    return NSMakeSize(side, side);
}
CR_BUILTIN_LAYOUT_INTRINSIC(NSProgressIndicator)
@end

/* the size of its picture, nothing without one */
@implementation NSImageView (CRIntrinsicSize)
- (NSSize)intrinsicContentSize {
    NSImage *image = self.image;
    return image ? image.size : NSZeroSize;
}
CR_BUILTIN_LAYOUT_INTRINSIC(NSImageView)
@end

/* a separator is a line one point thick (across a box wider than tall); the other boxes tell the size of the title they
   show */
@implementation NSBox (CRIntrinsicSize)
- (NSSize)intrinsicContentSize {
    if (self.boxType != NSBoxSeparator) return [self _titleIntrinsicSize];
    NSSize size = self.frame.size;
    return size.height > size.width ? NSMakeSize(1, NSViewNoIntrinsicMetric) : NSMakeSize(NSViewNoIntrinsicMetric, 1);
}
- (NSSize)_layoutIntrinsicContentSize {
    NSSize own = _CRBuiltinLayoutIntrinsicSize(self, [NSBox class]);
    BOOL none = own.width == NSViewNoIntrinsicMetric && own.height == NSViewNoIntrinsicMetric;
    return none ? [self _emptySize] : own;
}
@end

/* The container behaviour (subviews, constraints, solver) lives on NSView itself, so any view can host
   subviews. */
@implementation NSView (CRLayout)

- (void)_applyRequestedSizeWidth:(int)w height:(int)h {
    if (w != -2) _requestedWidth = w;
    if (h != -2) _requestedHeight = h;
    CRViewPeer peer = [self _peer];
    if (peer) {
        _crb_view_set_size_request(peer, _requestedWidth, _requestedHeight);
    }
}

/* The width and height a constraint asked for (0 or less: none) */
- (void)_requestedSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = _requestedWidth;
    if (outH) *outH = _requestedHeight;
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    int w = 0, h = 0;
    CRViewPeer peer = [self _peer];
    if (peer) {
        int minW = 0, minH = 0, natW = 0, natH = 0;
        _crb_view_preferred_size(peer, &minW, &minH, &natW, &natH);
        w = natW > 0 ? natW : minW;
        h = natH > 0 ? natH : minH;
    }
    if (_requestedWidth > 0) w = _requestedWidth;
    if (_requestedHeight > 0) h = _requestedHeight;
    if (outW) *outW = w;
    if (outH) *outH = h;
}

- (NSSize)_sizeRequestIntrinsicContentSize {
    return [self _layoutIntrinsicContentSize];
}

- (NSSize)_layoutIntrinsicContentSize {
    return [self intrinsicContentSize];
}

- (void)_syncSizeConstraints {
    int reqW = -1, reqH = -1, maxW = 0;
    NSSize intrinsic = [self _sizeRequestIntrinsicContentSize];
    if (intrinsic.width > 0.0) reqW = (int)intrinsic.width;
    if (intrinsic.height > 0.0) reqH = (int)intrinsic.height;

    if (_layoutConstraints) {
        for (NSLayoutConstraint *c in _layoutConstraints) {
            if (!c->_active || c->_hasSecond || c->_firstView != self) continue;
            if (c->_firstKind == _CRAnchorWidth) {
                if (c->_relation < 0) {
                    int bound = (int)c->_constant;
                    if (bound > 0 && (maxW == 0 || bound < maxW)) maxW = bound;
                } else if (c->_relation >= 0) {
                    int val = (int)c->_constant;
                    if (val > reqW) reqW = val;
                }
            } else if (c->_firstKind == _CRAnchorHeight) {
                if (c->_relation >= 0) {
                    int val = (int)c->_constant;
                    if (val > reqH) reqH = val;
                }
            }
        }
    }
    _maxRequestedWidth = maxW;
    if (reqW != _requestedWidth || reqH != _requestedHeight) {
        [self _applyRequestedSizeWidth:reqW height:reqH];
    }
}

- (void)_invalidateAutoLayout {
    CRViewPeer w = [self _peer];
    if (!w) return;
    _CRViewLayoutAsked();
    /* Walk up to the enclosing Auto Layout root so its measure & allocation re-run. */
    CRViewPeer cur = w;
    while (cur) {
        CRViewPeer p = _crb_view_parent(cur);
        if (!p || !_crb_view_hosts_subviews(p) || _crb_view_has_custom_layout(p)) {
            break;
        }
        cur = p;
    }
    /* The root re-solves the whole tree, but the toolkit may allocate a nested container again only when that
       container is queued itself (GTK skips one whose allocation did not change), so every container on the way is
       queued too: a constant changed between a view and its superview, which is not the root, places the view
       again. */
    for (CRViewPeer q = w; q && q != cur; q = _crb_view_parent(q)) {
        _crb_view_queue_layout(q);
    }
    _crb_view_queue_layout(cur);
}

- (void)_addConstraint:(NSLayoutConstraint *)constraint {
    if (!constraint) return;
    if (!_layoutConstraints) _layoutConstraints = [NSMutableArray array];
    if (![_layoutConstraints containsObject:constraint]) {
        [_layoutConstraints addObject:constraint];
    }
    [self _invalidateAutoLayout];
    [constraint->_firstView _documentChanged];
    [constraint->_secondView _documentChanged];
}

- (void)_removeConstraint:(NSLayoutConstraint *)constraint {
    if (!constraint || !_layoutConstraints) return;
    [_layoutConstraints removeObject:constraint];
    [self _invalidateAutoLayout];
    [constraint->_firstView _documentChanged];
    [constraint->_secondView _documentChanged];
}

- (void)_documentChanged {
    if ([_superview isKindOfClass:[NSScrollView class]] && [(NSScrollView *)_superview documentView] == self) {
        [(NSScrollView *)_superview _syncDocument];
    }
}

- (void)_emitContainerConstraintsIntoSolver:(void *)ctx {
    (void)ctx;
}

- (void)_setMaxRequestedWidth:(int)width { _maxRequestedWidth = width; }
- (int)_maxRequestedWidth { return _maxRequestedWidth; }

- (void)_noteAllocatedWidth:(int)w height:(int)h {
    if (_cr_overrides_set_frame(self)) {
        NSRect frame = _frame;
        if ([_superview isKindOfClass:[NSTabView class]]) frame.origin = [(NSTabView *)_superview contentRect].origin;
        /* (a widget has at least one pixel, also when the override keeps the view without a size) */
        if (MAX((int)frame.size.width, 1) != w) frame.size.width = w;
        if (MAX((int)frame.size.height, 1) != h) frame.size.height = h;
        _cr_give_frame(self, frame);
        _sizeAheadOfPeer = NO;
        return;
    }
    /* a page of a tab view is placed by the toolkit's own tab widget: it is where the tab view says its content is */
    if ([_superview isKindOfClass:[NSTabView class]]) _frame.origin = [(NSTabView *)_superview contentRect].origin;
    _sizeAheadOfPeer = NO;
    if ((int)_frame.size.width != w || (int)_frame.size.height != h) {
        NSRect old = _frame;
        _frame.size = NSMakeSize((CGFloat)w, (CGFloat)h);
        [self _postFrameChangeFrom:old];
    }
}

- (void)_layoutNow {
    /* (the allocation may add subviews again, and then comes here: once is enough) */
    static BOOL inside = NO;
    CRViewPeer peer = [self _peer];
    if (!peer || inside) return;
    int w = 0, h = 0;
    _crb_view_size(peer, &w, &h);
    /* (a view which was not allocated yet has the toolkit's default size, or none) */
    if (w <= 1 || h <= 1) return;
    /* A size which the toolkit has not given the widget yet is the one which counts: the widget's old one would become
       the frame again until then */
    BOOL ahead = _sizeAheadOfPeer;
    if (ahead) {
        w = MAX((int)_frame.size.width, 1);
        h = MAX((int)_frame.size.height, 1);
    }
    inside = YES;
    BOOL framesOnly = g_framesOnly; /* (a table which follows the frame of its scroll view places its rows) */
    g_framesOnly = NO;
    _CRViewLayoutAllocate(self, peer, w, h);
    g_framesOnly = framesOnly;
    inside = NO;
    _sizeAheadOfPeer = ahead;
}

/* solved: the layout of a view above has solved this one too. A table lays its rows out itself, when it has its size. */
static void _cr_frames_below(NSView *view, BOOL solved) {
    CRViewPeer peer = [view _peer];
    NSSize size = view.bounds.size;
    if (!peer || size.width < 1.0 || size.height < 1.0 || [view isKindOfClass:[NSTableView class]]) return;
    BOOL plain = _crb_view_hosts_subviews(peer) && !_crb_view_has_custom_layout(peer);
    if (plain && solved) {
        _cr_al_allocate_solved_children(view);
    } else if (plain) {
        _cr_al_allocate_tree(view, (int)size.width, (int)size.height);
    } else if ([view isKindOfClass:[NSSplitView class]]) {
        [view _layoutSubviewsWidth:(int)size.width height:(int)size.height];
    }
    for (NSView *sub in [view _viewsBelow]) _cr_frames_below(sub, plain && sub->_hasSolvedLayout);
}

/* The views below this one get the frames which the next layout of the toolkit would give them, in the size which this
   view has now */
- (void)_layoutFramesBelow {
    if (g_framesOnly) return;
    g_framesOnly = YES;
    _cr_frames_below(self, NO);
    g_framesOnly = NO;
}

- (void)_allocateInParentX:(int)x y:(int)y width:(int)w height:(int)h {
    [self _allocateInParentX:x y:y width:w height:h frameOrigin:NSMakePoint(x, y)];
}

- (void)_allocateInParentX:(int)x y:(int)y width:(int)w height:(int)h frameOrigin:(NSPoint)origin {
    if (_cr_overrides_set_frame(self)) {
        _cr_give_frame(self, NSMakeRect(origin.x, origin.y, MAX(w, 1), MAX(h, 1)));
        /* (the override may have made it another frame) */
        _cr_place_peer(self, x + _frame.origin.x - origin.x, y + _frame.origin.y - origin.y);
        return;
    }
    NSRect old = _frame;
    [self _placeInParentX:x y:y width:w height:h];
    _frame.origin = origin;
    [self _postFrameChangeFrom:old];
}

- (void)_placeInParentX:(int)x y:(int)y width:(int)w height:(int)h {
    if (w < 1) w = 1;
    if (h < 1) h = 1;
    /* The allocated frame; the design frame (the autoresizing basis) is left alone */
    _frame = NSMakeRect((CGFloat)x, (CGFloat)y, (CGFloat)w, (CGFloat)h);
    CRViewPeer peer = [self _peer];
    if (g_framesOnly) {
        _sizeAheadOfPeer = _originAheadOfPeer = YES;
    } else if (peer) {
        /* (before the views in this one are placed: what they convert goes by the widget, the y of the frame may still
           be counted from the top) */
        _sizeAheadOfPeer = NO;
        _originAheadOfPeer = NO;
        _crb_view_place(peer, x, y, w, h);
    }
}

/* The frame a child would have in this view if only its autoresizing mask applied, in the parent's
   (non-flipped, origin at the bottom left) coordinates. */
- (NSRect)_autoresizedFrameForParentWidth:(int)W height:(int)H {
    NSSize size = NSMakeSize((CGFloat)W, (CGFloat)H);
    return [self _designFrameAutoresizedFrom:_superview ? _superview->_designFrame.size : size to:size];
}

/* The design frame, one in a superview of the size `from`, when the superview gets the size `to`, as the autoresizing
   mask says */
- (NSRect)_designFrameAutoresizedFrom:(NSSize)from to:(NSSize)to {
    NSRect f = _CRFrameAutoresized(_designFrame, self.autoresizingMask, from, to);
    if (f.size.width < 0.0) f.size.width = 0.0;
    if (f.size.height < 0.0) f.size.height = 0.0;
    return f;
}

- (void)_autoresizeSubviewsFromSize:(NSSize)oldSize {
    NSSize size = _designFrame.size;
    if (!self.autoresizesSubviews || NSEqualSizes(oldSize, size)) return;
    /* a stack or grid places its views itself */
    if ([self isKindOfClass:[NSStackView class]] || [self isKindOfClass:[NSGridView class]]) return;
    for (NSView *sub in _subviews) {
        if (!sub.translatesAutoresizingMaskIntoConstraints || sub.autoresizingMask == 0) continue;
        NSSize subOld = sub->_designFrame.size;
        NSRect frame = [sub _designFrameAutoresizedFrom:oldSize to:size];
        /* (AppKit: a margin which shares the change does not become negative, one which takes all of it does) */
        NSUInteger m = sub.autoresizingMask;
        if ((m & NSViewMinXMargin) && (m & (NSViewWidthSizable | NSViewMaxXMargin))) frame.origin.x = MAX(frame.origin.x, 0.0);
        if ((m & NSViewMinYMargin) && (m & (NSViewHeightSizable | NSViewMaxYMargin))) frame.origin.y = MAX(frame.origin.y, 0.0);
        NSRect old = sub->_frame;
        sub->_designFrame = frame;
        /* the frame: the design frame with its share of what the layout gives this view beyond its design size */
        NSRect now = [sub _designFrameAutoresizedFrom:size to:_frame.size];
        BOOL told = _cr_overrides_set_frame(sub);
        if (told) _cr_give_frame(sub, now);
        else sub->_frame = now;
        sub->_sizeAheadOfPeer = YES;
        [sub _autoresizeSubviewsFromSize:subOld];
        if (!told) [sub _postFrameChangeFrom:old];
    }
}

- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    _cr_al_allocate_tree(self, W, H);
}

- (void)_measureOwnLayoutVertical:(BOOL)vertical minimum:(int *)minimum natural:(int *)natural {
    (void)vertical;
    *minimum = 0;
    *natural = 0;
}

@end
