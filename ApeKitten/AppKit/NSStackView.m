/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSStackView: a view whose arranged subviews are placed by constraints of its own (NSViewLayout.m).
 *
 * The defaults are AppKit's: views are centred across the stack, packed at its start (gravity areas) 8 points apart,
 * and keep their own size. A view which has no size of its own along an axis (a separator, a slider, a scroll view, a
 * plain view) takes what is left. For that the stack pulls its end to its last view and, across, its views to its edges,
 * with its hugging priority (250 unless the program sets another one), the same as the content hugging of most views: a
 * view which hugs less is stretched.
 * Where the pulls and the hugging weigh the same, much weaker constraints decide as AppKit's engine mostly does: a view
 * keeps its size, and of a stack in a stack along the same axis the inner one gets the room.
 */

#import "_CRViewLayout.h"
#import "CRCassowary.h"

#define CR_STACK_MAX_HUGGING 999.0
/* What decides between equals; all weaker than any priority a program can give (1 is the least). Strongest first: the
   line of the baselines to the edge of the row; the views' own sizes; the end of a stack to its last view, the outer
   stack's before that of one inside; and the sizes of the stacks which can leave room at their end or around their
   views, so that the first of them gets it. */
#define CR_TIE_BASELINE 0.7
#define CR_TIE_VIEW 0.6
#define CR_TIE_SIZELESS 0.5
#define CR_TIE_END 0.45
#define CR_TIE_STACK 0.4

@implementation NSStackView {
    NSUserInterfaceLayoutOrientation _orientation;
    CGFloat _spacing;
    NSEdgeInsets _edgeInsets;
    NSMutableArray<NSView *> *_arrangedSubviews;
    NSInteger _alignment;
    NSLayoutPriority _stackHuggingH, _stackHuggingV;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _orientation = NSUserInterfaceLayoutOrientationHorizontal;
        _alignment = NSLayoutAttributeCenterY;
        _spacing = 8.0;
        _distribution = NSStackViewDistributionGravityAreas;
        _detachesHiddenViews = YES;
        _stackHuggingH = _stackHuggingV = NSLayoutPriorityDefaultLow;
        _arrangedSubviews = [NSMutableArray array];
    }
    return self;
}

/* As AppKit (measured on macOS 27): the alignment turns with the stack, to the edge (the top is the leading one) or the
   centre of the other axis. The baselines have no counterpart and stay. */
static NSInteger stack_turned_alignment(NSInteger alignment, BOOL vertical) {
    switch (alignment) {
        case NSLayoutAttributeTop: return vertical ? NSLayoutAttributeLeading : alignment;
        case NSLayoutAttributeBottom: return vertical ? NSLayoutAttributeTrailing : alignment;
        case NSLayoutAttributeCenterY: return vertical ? NSLayoutAttributeCenterX : alignment;
        case NSLayoutAttributeLeft:
        case NSLayoutAttributeLeading: return vertical ? alignment : NSLayoutAttributeTop;
        case NSLayoutAttributeRight:
        case NSLayoutAttributeTrailing: return vertical ? alignment : NSLayoutAttributeBottom;
        case NSLayoutAttributeCenterX: return vertical ? alignment : NSLayoutAttributeCenterY;
        default: return alignment;
    }
}

- (NSUserInterfaceLayoutOrientation)orientation { return _orientation; }
- (void)setOrientation:(NSUserInterfaceLayoutOrientation)orientation {
    if (_orientation == orientation) return;
    _orientation = orientation;
    _alignment = stack_turned_alignment(_alignment, orientation == NSUserInterfaceLayoutOrientationVertical);
    [self _invalidateAutoLayout];
}

- (CGFloat)spacing { return _spacing; }
- (void)setSpacing:(CGFloat)spacing {
    if (_spacing == spacing) return;
    _spacing = spacing;
    [self _invalidateAutoLayout];
}

- (NSEdgeInsets)edgeInsets { return _edgeInsets; }
- (void)setEdgeInsets:(NSEdgeInsets)edgeInsets {
    _edgeInsets = edgeInsets;
    [self _invalidateAutoLayout];
}

- (void)setDistribution:(NSInteger)distribution {
    if (_distribution == distribution) return;
    _distribution = distribution;
    [self _invalidateAutoLayout];
}

- (NSInteger)alignment { return _alignment; }

/* As AppKit (measured on macOS 27): an alignment of the other axis turns the stack (Leading makes a row a column), and
   Width and Height read back as none, which aligns like Trailing or Bottom. */
- (void)setAlignment:(NSInteger)alignment {
    NSUserInterfaceLayoutOrientation orientation = _orientation;
    switch (alignment) {
        case NSLayoutAttributeWidth:
        case NSLayoutAttributeHeight:
            alignment = NSLayoutAttributeNotAnAttribute;
            break;
        case NSLayoutAttributeLeft:
        case NSLayoutAttributeRight:
        case NSLayoutAttributeLeading:
        case NSLayoutAttributeTrailing:
        case NSLayoutAttributeCenterX:
            orientation = NSUserInterfaceLayoutOrientationVertical;
            break;
        case NSLayoutAttributeTop:
        case NSLayoutAttributeBottom:
        case NSLayoutAttributeCenterY:
        case NSLayoutAttributeFirstBaseline:
        case NSLayoutAttributeLastBaseline:
            orientation = NSUserInterfaceLayoutOrientationHorizontal;
            break;
        default:
            break;
    }
    if (_alignment == alignment && _orientation == orientation) return;
    _alignment = alignment;
    _orientation = orientation;
    [self _invalidateAutoLayout];
}

- (void)setDetachesHiddenViews:(BOOL)detachesHiddenViews {
    if (_detachesHiddenViews == detachesHiddenViews) return;
    _detachesHiddenViews = detachesHiddenViews;
    [self _invalidateAutoLayout];
}

+ (instancetype)stackViewWithViews:(NSArray<NSView *> *)views {
    NSStackView *sv = [[self alloc] initWithFrame:NSZeroRect];
    for (NSView *v in views) {
        [sv addArrangedSubview:v];
    }
    return sv;
}

- (NSArray<NSView *> *)arrangedSubviews {
    return _arrangedSubviews ? [_arrangedSubviews copy] : @[];
}

- (void)addArrangedSubview:(NSView *)view {
    [self insertArrangedSubview:view atIndex:(NSInteger)_arrangedSubviews.count];
}

/* As AppKit (measured on macOS 27): a view which is arranged already moves; the index counts without it, and one past the
   end is the end. The order of the subviews is another one: a new view is the last of them, and a move changes nothing
   there. */
- (void)insertArrangedSubview:(NSView *)view atIndex:(NSInteger)insertionIndex {
    if (!view) return;
    if (insertionIndex < 0 || (NSUInteger)insertionIndex > _arrangedSubviews.count) {
        /* (Apple's raises NSInternalInconsistencyException) */
        fprintf(stderr, "[AppKit] insertArrangedSubview:atIndex: index %ld is beyond the %lu views of the stack view\n",
                (long)insertionIndex, (unsigned long)_arrangedSubviews.count);
        abort();
    }
    [_arrangedSubviews removeObject:view];
    [_arrangedSubviews insertObject:view atIndex:MIN((NSUInteger)insertionIndex, _arrangedSubviews.count)];
    /* as AppKit does: the stack places the view, its frame says nothing about its size */
    view.translatesAutoresizingMaskIntoConstraints = NO;
    if (view.superview != self) [self addSubview:view];
    [self _invalidateAutoLayout];
}

/* As AppKit: a subview which leaves the stack is no longer arranged */
- (void)willRemoveSubview:(NSView *)subview {
    [super willRemoveSubview:subview];
    [_arrangedSubviews removeObject:subview];
}

- (void)removeArrangedSubview:(NSView *)view {
    if (!view || !_arrangedSubviews) return;
    [_arrangedSubviews removeObject:view];
    [self _invalidateAutoLayout];
}

/* How hard the stack pulls its edges to its views. The content hugging, which every view has, is another value and does
   nothing in a stack, which has no size of its own beside that of its views (as measured on macOS 27). */
- (void)setHuggingPriority:(NSLayoutPriority)huggingPriority forOrientation:(NSLayoutConstraintOrientation)orientation {
    if (orientation == NSLayoutConstraintOrientationHorizontal) {
        _stackHuggingH = huggingPriority;
    } else {
        _stackHuggingV = huggingPriority;
    }
    [self _invalidateAutoLayout];
}

- (NSLayoutPriority)huggingPriorityForOrientation:(NSLayoutConstraintOrientation)orientation {
    return orientation == NSLayoutConstraintOrientationHorizontal ? _stackHuggingH : _stackHuggingV;
}

/* Whether an arranged view is a stack which can be longer along this one than its views: room at its end, or around them
   when they lie across */
- (BOOL)_leavesRoomInside:(NSView *)view {
    if (![view isKindOfClass:[NSStackView class]]) return NO;
    NSStackView *inner = (NSStackView *)view;
    return inner.orientation != _orientation || inner.distribution == NSStackViewDistributionGravityAreas;
}

- (BOOL)_leavesOutHiddenView:(NSView *)view {
    return _detachesHiddenViews && [_arrangedSubviews containsObject:view];
}

- (void)_emitContainerConstraintsIntoSolver:(void *)rawCtx {
    _CRLayoutSolveCtx *ctx = (_CRLayoutSolveCtx *)rawCtx;
    uint32_t sL = 0, sT = 0, sW = 0, sH = 0;
    _cr_layout_ctx_get_vars(ctx, self, &sL, &sT, &sW, &sH);
    if (!sL) return;

    NSMutableArray<NSView *> *vis = [NSMutableArray arrayWithCapacity:_arrangedSubviews.count];
    for (NSView *v in _arrangedSubviews) {
        if (_detachesHiddenViews && v.isHidden) continue;
        uint32_t cL = 0;
        _cr_layout_ctx_get_vars(ctx, v, &cL, NULL, NULL, NULL);
        if (cL) [vis addObject:v];
    }

    double inL = (double)_edgeInsets.left;
    double inR = (double)_edgeInsets.right;
    double inT = (double)_edgeInsets.top;
    double inB = (double)_edgeInsets.bottom;
    double sp  = (double)_spacing;

    NSUInteger n = vis.count;
    if (n == 0) {
        uint32_t vw[1] = { sW }; double cw[1] = { 1.0 };
        uint32_t vh[1] = { sH }; double ch[1] = { 1.0 };
        if (inL + inR > 0.0) _cr_layout_ctx_add_eq(ctx, vw, cw, 1, -(inL + inR), 1, 750.0);
        if (inT + inB > 0.0) _cr_layout_ctx_add_eq(ctx, vh, ch, 1, -(inT + inB), 1, 750.0);
        return;
    }

    BOOL horizontal = (_orientation == NSUserInterfaceLayoutOrientationHorizontal);
    BOOL fillEqually = (_distribution == NSStackViewDistributionFillEqually);
    BOOL gravityAreas = (_distribution == NSStackViewDistributionGravityAreas);
    NSInteger alignment = self.alignment;

    /* Which view takes the room which is left when priorities do not say, as AppKit's engine picks it: a view with no
       size of its own along the stack before one with; of the former the last in a row and the first in a column, of
       the latter the first. Each asks for no size at all, a little harder than the one which gets the room, and weaker
       than any priority a program can give (1 is the least): AppKit's engine only picks among what the constraints
       leave open, so a view whose compression resistance or a stack whose hugging is 1 still has its way (a slider
       which resists and hugs at 1 beside a field of a fixed width fills the row, macOS 27). */
    BOOL allIntrinsic = YES;
    for (NSUInteger i = 0; i < n; i++) {
        uint32_t cW = 0, cH = 0;
        _cr_layout_ctx_get_vars(ctx, vis[i], NULL, NULL, &cW, &cH);
        BOOL intrinsic = _cr_layout_ctx_intrinsic(ctx, vis[i], !horizontal, NULL);
        allIntrinsic = allIntrinsic && intrinsic;
        NSUInteger rank = !intrinsic && horizontal ? n - 1 - i : i;
        double tie = !intrinsic ? CR_TIE_SIZELESS : [self _leavesRoomInside:vis[i]] ? CR_TIE_STACK : CR_TIE_VIEW;
        double priority = tie + 0.0001 * (double)(rank < 400 ? rank : 400);
        uint32_t size[1] = { horizontal ? cW : cH };
        double one[1] = { 1.0 };
        _cr_layout_ctx_add_eq(ctx, size, one, 1, 0.0, 0, priority);
        /* across, all keep their size */
        size[0] = horizontal ? cH : cW;
        _cr_layout_ctx_add_eq(ctx, size, one, 1, 0.0, 0, CR_TIE_VIEW);
    }
    /* Equal spacing and centering give the room to the gaps; with a view which has no size of its own that one takes
       it instead */
    BOOL equalSpacing = _distribution == NSStackViewDistributionEqualSpacing && allIntrinsic && n > 1;
    BOOL equalCentering = _distribution == NSStackViewDistributionEqualCentering && allIntrinsic && n > 1;
    int firstSize = 0;
    BOOL proportional = _distribution == NSStackViewDistributionFillProportionally && allIntrinsic;
    if (proportional) _cr_layout_ctx_intrinsic(ctx, vis[0], !horizontal, &firstSize);
    uint32_t gap = equalSpacing ? _cr_layout_ctx_new_var(ctx) : 0;
    uint32_t distance = equalCentering ? _cr_layout_ctx_new_var(ctx) : 0;

    int depth = 0;
    for (NSView *up = self.superview; up; up = up.superview) depth += [up isKindOfClass:[NSStackView class]];
    double tieEnd = CR_TIE_END - 0.0001 * (double)MIN(depth, 90);
    /* (never required: a view of a fixed size would leave no solution) */
    double endPri = MIN(CR_STACK_MAX_HUGGING, (double)(horizontal ? _stackHuggingH : _stackHuggingV));
    double crossPri = MIN(CR_STACK_MAX_HUGGING, (double)(horizontal ? _stackHuggingV : _stackHuggingH));

    /* The line on which a row puts the baselines of its views. A row which is higher than they need has them at its top,
       with the last baselines at its bottom: its hugging pulls as hard at the tops as at the bottoms and does not
       decide it. */
    BOOL lastBaseline = alignment == NSLayoutAttributeLastBaseline;
    uint32_t rowBaseline = 0;
    if (horizontal && (lastBaseline || alignment == NSLayoutAttributeFirstBaseline)) {
        rowBaseline = _cr_layout_ctx_new_var(ctx);
        uint32_t vs[3] = { rowBaseline, sT, sH }; double cs[3] = { 1.0, -1.0, -1.0 };
        _cr_layout_ctx_add_eq(ctx, vs, cs, lastBaseline ? 3 : 2, lastBaseline ? inB : -inT, 0, CR_TIE_BASELINE);
    }

    uint32_t firstL = 0, firstT = 0, firstW = 0, firstH = 0;
    _cr_layout_ctx_get_vars(ctx, vis[0], &firstL, &firstT, &firstW, &firstH);

    uint32_t prevL = 0, prevT = 0, prevW = 0, prevH = 0;
    for (NSUInteger i = 0; i < n; i++) {
        uint32_t cL = 0, cT = 0, cW = 0, cH = 0;
        _cr_layout_ctx_get_vars(ctx, vis[i], &cL, &cT, &cW, &cH);

        uint32_t pos = horizontal ? cL : cT, len = horizontal ? cW : cH;
        uint32_t prevPos = horizontal ? prevL : prevT, prevLen = horizontal ? prevW : prevH;
        if (i > 0) {
            uint32_t vs[4] = { pos, prevPos, prevLen, gap };
            double cs[4] = { 1.0, -1.0, -1.0, -1.0 };
            if (equalSpacing) {
                _cr_layout_ctx_add_eq(ctx, vs, cs, 3, -sp, 1, CR_REQUIRED);
                _cr_layout_ctx_add_eq(ctx, vs, cs, 4, 0.0, 0, 995.0);
            } else if (equalCentering) {
                uint32_t centers[5] = { pos, len, prevPos, prevLen, distance };
                double weights[5] = { 1.0, 0.5, -1.0, -0.5, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 3, -sp, 1, CR_REQUIRED);
                _cr_layout_ctx_add_eq(ctx, centers, weights, 5, 0.0, 0, 995.0);
            } else {
                _cr_layout_ctx_add_eq(ctx, vs, cs, 3, -sp, 0, CR_REQUIRED);
            }
        }
        /* lengths in the ratio of the views' own */
        int ownSize = 0;
        if (proportional && i > 0 && firstSize > 0 && _cr_layout_ctx_intrinsic(ctx, vis[i], !horizontal, &ownSize)) {
            uint32_t vs[2] = { len, horizontal ? firstW : firstH };
            double cs[2] = { (double)firstSize, -(double)ownSize };
            _cr_layout_ctx_add_eq(ctx, vs, cs, 2, 0.0, 0, 995.0);
        }

        if (horizontal) {
            /* Primary axis (X): chain leading -> trailing with spacing */
            if (i == 0) {
                uint32_t vs[2] = { cL, sL }; double cs[2] = { 1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -inL, 0, CR_REQUIRED);
            }
            if (i + 1 == n) {
                uint32_t vs[4] = { cL, cW, sL, sW }; double cs[4] = { 1.0, 1.0, -1.0, -1.0 };
                if (gravityAreas) {
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inR, -1, CR_REQUIRED);
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inR, 0, endPri);
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inR, 0, tieEnd);
                } else {
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inR, 0, CR_REQUIRED);
                }
            }
            if (fillEqually && i > 0) {
                uint32_t vs[2] = { cW, firstW }; double cs[2] = { 1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 2, 0.0, 0, 995.0);
            }

            /* Cross axis (Y): containment + alignment */
            uint32_t vTop[2] = { cT, sT }; double cTop[2] = { 1.0, -1.0 };
            uint32_t vBot[4] = { cT, cH, sT, sH }; double cBot[4] = { 1.0, 1.0, -1.0, -1.0 };
            _cr_layout_ctx_add_eq(ctx, vTop, cTop, 2, -inT, 1, CR_REQUIRED);
            _cr_layout_ctx_add_eq(ctx, vBot, cBot, 4, inB, -1, CR_REQUIRED);

            /* The stack hugs its views, so a view with no height of its own (a plain view, a vertical slider), or one
               which hugs its height less, fills it */
            _cr_layout_ctx_add_eq(ctx, vTop, cTop, 2, -inT, 0, crossPri);
            _cr_layout_ctx_add_eq(ctx, vBot, cBot, 4, inB, 0, crossPri);

            if (alignment == NSLayoutAttributeTop) {
                _cr_layout_ctx_add_eq(ctx, vTop, cTop, 2, -inT, 0, 990.0);
            } else if (alignment == NSLayoutAttributeBottom || alignment == NSLayoutAttributeNotAnAttribute) {
                _cr_layout_ctx_add_eq(ctx, vBot, cBot, 4, inB, 0, 990.0);
            } else if (rowBaseline) {
                uint32_t vs[3]; double cs[3], constant = 0.0;
                int terms = _cr_layout_ctx_row_baseline(ctx, vis[i], lastBaseline, vs, cs, &constant);
                if (terms > 0) {
                    vs[terms] = rowBaseline;
                    cs[terms] = -1.0;
                    _cr_layout_ctx_add_eq(ctx, vs, cs, terms + 1, constant, 0, 990.0);
                }
            } else {
                /* Default / CenterY: center vertically */
                uint32_t vCY[4] = { cT, cH, sT, sH }; double cCY[4] = { 1.0, 0.5, -1.0, -0.5 };
                _cr_layout_ctx_add_eq(ctx, vCY, cCY, 4, -0.5 * (inT - inB), 0, 990.0);
            }
        } else {
            /* Vertical stack — primary axis (Y) */
            if (i == 0) {
                uint32_t vs[2] = { cT, sT }; double cs[2] = { 1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -inT, 0, CR_REQUIRED);
            }
            if (i + 1 == n) {
                uint32_t vs[4] = { cT, cH, sT, sH }; double cs[4] = { 1.0, 1.0, -1.0, -1.0 };
                if (gravityAreas) {
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inB, -1, CR_REQUIRED);
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inB, 0, endPri);
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inB, 0, tieEnd);
                } else {
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inB, 0, CR_REQUIRED);
                }
            }
            if (fillEqually && i > 0) {
                uint32_t vs[2] = { cH, firstH }; double cs[2] = { 1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 2, 0.0, 0, 995.0);
            }

            /* Cross axis (X): containment + alignment */
            uint32_t vLead[2] = { cL, sL }; double cLead[2] = { 1.0, -1.0 };
            uint32_t vTrail[4] = { cL, cW, sL, sW }; double cTrail[4] = { 1.0, 1.0, -1.0, -1.0 };
            _cr_layout_ctx_add_eq(ctx, vLead, cLead, 2, -inL, 1, CR_REQUIRED);
            _cr_layout_ctx_add_eq(ctx, vTrail, cTrail, 4, inR, -1, CR_REQUIRED);

            if (alignment == NSLayoutAttributeTrailing || alignment == NSLayoutAttributeRight ||
                alignment == NSLayoutAttributeNotAnAttribute) {
                _cr_layout_ctx_add_eq(ctx, vTrail, cTrail, 4, inR, 0, 990.0);
            } else if (alignment == NSLayoutAttributeCenterX) {
                uint32_t vCX[4] = { cL, cW, sL, sW }; double cCX[4] = { 1.0, 0.5, -1.0, -0.5 };
                _cr_layout_ctx_add_eq(ctx, vCX, cCX, 4, -0.5 * (inL - inR), 0, 990.0);
            } else {
                /* leading, also a baseline which was set before the stack was turned */
                _cr_layout_ctx_add_eq(ctx, vLead, cLead, 2, -inL, 0, 990.0);
            }

            /* A view with no width of its own takes the stack's, whatever the alignment */
            _cr_layout_ctx_add_eq(ctx, vLead, cLead, 2, -inL, 0, crossPri);
            _cr_layout_ctx_add_eq(ctx, vTrail, cTrail, 4, inR, 0, crossPri);
        }

        prevL = cL; prevT = cT; prevW = cW; prevH = cH;
    }
}

@end
