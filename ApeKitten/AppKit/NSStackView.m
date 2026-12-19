/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSStackView: a view whose arranged subviews are placed by constraints of its own (NSViewLayout.m) */

#import "_CRViewLayout.h"
#import "CRCassowary.h"

@implementation NSStackView {
    NSUserInterfaceLayoutOrientation _orientation;
    CGFloat _spacing;
    NSEdgeInsets _edgeInsets;
    NSMutableArray<NSView *> *_arrangedSubviews;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _orientation = NSUserInterfaceLayoutOrientationHorizontal;
        _spacing = 0.0;
        _detachesHiddenViews = YES;
        _arrangedSubviews = [NSMutableArray array];
    }
    return self;
}

- (NSUserInterfaceLayoutOrientation)orientation { return _orientation; }
- (void)setOrientation:(NSUserInterfaceLayoutOrientation)orientation {
    if (_orientation == orientation) return;
    _orientation = orientation;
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

- (void)setAlignment:(NSInteger)alignment {
    if (_alignment == alignment) return;
    _alignment = alignment;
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
    if (!view) return;
    if (!_arrangedSubviews) _arrangedSubviews = [NSMutableArray array];
    if (![_arrangedSubviews containsObject:view]) {
        [_arrangedSubviews addObject:view];
    }
    [self addSubview:view];
    [self _invalidateAutoLayout];
}

- (void)removeArrangedSubview:(NSView *)view {
    if (!view || !_arrangedSubviews) return;
    [_arrangedSubviews removeObject:view];
    [self _invalidateAutoLayout];
}

- (void)setHuggingPriority:(NSLayoutPriority)huggingPriority forOrientation:(NSLayoutConstraintOrientation)orientation {
    [self setContentHuggingPriority:huggingPriority forOrientation:orientation];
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

    uint32_t firstL = 0, firstT = 0, firstW = 0, firstH = 0;
    _cr_layout_ctx_get_vars(ctx, vis[0], &firstL, &firstT, &firstW, &firstH);

    uint32_t prevL = 0, prevT = 0, prevW = 0, prevH = 0;
    for (NSUInteger i = 0; i < n; i++) {
        uint32_t cL = 0, cT = 0, cW = 0, cH = 0;
        _cr_layout_ctx_get_vars(ctx, vis[i], &cL, &cT, &cW, &cH);

        if (horizontal) {
            /* Primary axis (X): chain leading -> trailing with spacing */
            if (i == 0) {
                uint32_t vs[2] = { cL, sL }; double cs[2] = { 1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -inL, 0, CR_REQUIRED);
            } else {
                uint32_t vs[3] = { cL, prevL, prevW }; double cs[3] = { 1.0, -1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 3, -sp, 0, CR_REQUIRED);
            }
            if (i + 1 == n) {
                uint32_t vs[4] = { cL, cW, sL, sW }; double cs[4] = { 1.0, 1.0, -1.0, -1.0 };
                if (gravityAreas) {
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inR, -1, CR_REQUIRED);
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inR, 0, 250.0);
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

            /* The stack hugs its views, so a view with no height of its own (a plain view, a vertical slider)
               fills it. Weaker than the default content hugging: views with a height keep it. */
            _cr_layout_ctx_add_eq(ctx, vTop, cTop, 2, -inT, 0, MIN(200.0, (double)_huggingV));
            _cr_layout_ctx_add_eq(ctx, vBot, cBot, 4, inB, 0, MIN(200.0, (double)_huggingV));

            if (_alignment == NSLayoutAttributeTop) {
                _cr_layout_ctx_add_eq(ctx, vTop, cTop, 2, -inT, 0, 990.0);
            } else if (_alignment == NSLayoutAttributeBottom) {
                _cr_layout_ctx_add_eq(ctx, vBot, cBot, 4, inB, 0, 990.0);
            } else if (_alignment == NSLayoutAttributeHeight) {
                _cr_layout_ctx_add_eq(ctx, vTop, cTop, 2, -inT, 0, 990.0);
                _cr_layout_ctx_add_eq(ctx, vBot, cBot, 4, inB, 0, 990.0);
            } else {
                /* Default / CenterY / FirstBaseline / LastBaseline: center vertically */
                uint32_t vCY[4] = { cT, cH, sT, sH }; double cCY[4] = { 1.0, 0.5, -1.0, -0.5 };
                _cr_layout_ctx_add_eq(ctx, vCY, cCY, 4, -0.5 * (inT - inB), 0, 990.0);
            }
        } else {
            /* Vertical stack — primary axis (Y) */
            if (i == 0) {
                uint32_t vs[2] = { cT, sT }; double cs[2] = { 1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -inT, 0, CR_REQUIRED);
            } else {
                uint32_t vs[3] = { cT, prevT, prevH }; double cs[3] = { 1.0, -1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 3, -sp, 0, CR_REQUIRED);
            }
            if (i + 1 == n) {
                uint32_t vs[4] = { cT, cH, sT, sH }; double cs[4] = { 1.0, 1.0, -1.0, -1.0 };
                if (gravityAreas) {
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inB, -1, CR_REQUIRED);
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inB, 0, 250.0);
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

            if (_alignment == NSLayoutAttributeLeading || _alignment == NSLayoutAttributeLeft) {
                _cr_layout_ctx_add_eq(ctx, vLead, cLead, 2, -inL, 0, 990.0);
            } else if (_alignment == NSLayoutAttributeTrailing || _alignment == NSLayoutAttributeRight) {
                _cr_layout_ctx_add_eq(ctx, vTrail, cTrail, 4, inR, 0, 990.0);
            } else if (_alignment == NSLayoutAttributeCenterX) {
                uint32_t vCX[4] = { cL, cW, sL, sW }; double cCX[4] = { 1.0, 0.5, -1.0, -0.5 };
                _cr_layout_ctx_add_eq(ctx, vCX, cCX, 4, -0.5 * (inL - inR), 0, 990.0);
            } else {
                /* Default / NSLayoutAttributeWidth: fill stack width (beaten by Required child width) */
                _cr_layout_ctx_add_eq(ctx, vLead, cLead, 2, -inL, 0, 990.0);
                _cr_layout_ctx_add_eq(ctx, vTrail, cTrail, 4, inR, 0, 990.0);
            }
        }

        prevL = cL; prevT = cT; prevW = cW; prevH = cH;
    }
}

@end
