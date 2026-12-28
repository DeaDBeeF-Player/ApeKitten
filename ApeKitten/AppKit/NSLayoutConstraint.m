/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Constraints, anchors and layout guides. The solver which evaluates them is in NSViewLayout.m. */

#import "_CRViewLayout.h"
#import "_CRAnimation.h"
#import <QuartzCore/QuartzCore.h>

@implementation NSLayoutConstraint

@synthesize animations = _animations;

- (instancetype)animator { return _CRAnimatorOf(self); }

- (id)animationForKey:(NSAnimatablePropertyKey)key {
    return self.animations[key] ?: [[self class] defaultAnimationForKey:key];
}

/* (as in AppKit without a curve, so at an even pace) */
+ (id)defaultAnimationForKey:(NSAnimatablePropertyKey)key {
    return [key isEqualToString:@"constant"] ? [CABasicAnimation animation] : nil;
}

- (BOOL)_crTellsOfNewValueForKey:(NSString *)key { return [key isEqualToString:@"constant"]; }

- (BOOL)_crShowsAnimationOfKey:(NSString *)key {
    (void)key;
    return _active && [self _crWindow].visible;
}

- (NSWindow *)_crWindow {
    NSView *view = _firstView ?: _secondView;
    return view.window;
}

- (BOOL)isActive {
    return _active;
}

- (void)setConstant:(CGFloat)constant {
    [self _storeConstant:constant];
    _CRAnimationValueWasSet(self, @"constant");
}

- (void)_storeConstant:(CGFloat)constant {
    if (constant == _constant) return;
    _constant = constant;
    if (!_active) return;
    NSView *v1 = _firstView;
    if (!_hasSecond && v1) {
        [v1 _syncSizeConstraints];
    }
    NSView *target = _ownerView ?: (v1 ?: _secondView);
    [target _invalidateAutoLayout];
}

- (CGFloat)constant {
    return _constant;
}

- (void)setActive:(BOOL)active {
    if (active == _active) return;
    _active = active;
    NSView *v1 = _firstView;
    NSView *v2 = _secondView;

    if (!active) {
        NSView *owner = _ownerView;
        _ownerView = nil;
        if (owner) {
            [owner _removeConstraint:self];
        }
        if (!_hasSecond && v1) {
            [v1 _syncSizeConstraints];
        }
        [(owner ?: (v1 ?: v2)) _invalidateAutoLayout];
        return;
    }

    NSView *container = nil;
    if (v1 && v2 && v1 != v2) {
        /* A constraint between two views belongs to their nearest common ancestor, which may be one of
           them (a view tied to its own child is evaluated by that view itself). */
        for (NSView *x = v1; x && !container; x = x.superview) {
            for (NSView *y = v2; y; y = y.superview) {
                if (x == y) { container = x; break; }
            }
        }
    }
    if (!container) {
        /* Single-view constraints (width/height == C, width == height) live directly on v1 so they
           survive activation before v1 is added to a superview. */
        container = v1 ?: v2;
    }
    if (container) {
        _ownerView = container;
        [container _addConstraint:self];
    }
    if (!_hasSecond && v1) {
        [v1 _syncSizeConstraints];
    }
}

+ (void)activateConstraints:(NSArray<NSLayoutConstraint *> *)constraints {
    if (!constraints) return;
    NSUInteger count = [constraints count];
    for (NSUInteger i = 0; i < count; i++) {
        NSLayoutConstraint *c = [constraints objectAtIndex:i];
        [c setActive:YES];
    }
}

+ (void)deactivateConstraints:(NSArray<NSLayoutConstraint *> *)constraints {
    if (!constraints) return;
    NSUInteger count = [constraints count];
    for (NSUInteger i = 0; i < count; i++) {
        NSLayoutConstraint *c = [constraints objectAtIndex:i];
        [c setActive:NO];
    }
}

@end

void _CRViewRemoveConstraintsToView(NSView *container, NSView *view) {
    for (NSView *anc = container; anc; anc = anc->_superview) {
        if (!anc->_layoutConstraints) continue;
        for (NSInteger i = (NSInteger)anc->_layoutConstraints.count - 1; i >= 0; i--) {
            NSLayoutConstraint *c = anc->_layoutConstraints[(NSUInteger)i];
            if (c->_firstView == view || c->_secondView == view) {
                c->_active = NO;
                c->_ownerView = nil;
                [anc->_layoutConstraints removeObjectAtIndex:(NSUInteger)i];
            }
        }
    }
}

@implementation NSLayoutAnchor

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintEqualToAnchor:anchor constant:0.0];
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c {
    NSLayoutConstraint *constraint = [[NSLayoutConstraint alloc] init];
    constraint->_firstView = _view;
    constraint->_firstKind = _kind;
    constraint->_secondView = anchor ? anchor->_view : nil;
    constraint->_secondKind = anchor ? anchor->_kind : _CRAnchorLeading;
    constraint->_constant = c;
    constraint->_multiplier = 1.0;
    constraint->_hasSecond = (anchor != nil);
    constraint.priority = NSLayoutPriorityRequired;
    return constraint;
}

/* Inequalities: an equality with its relation changed (1: >=, -1: <=), which the solver takes as it is */
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintGreaterThanOrEqualToAnchor:anchor constant:0.0];
}

- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c {
    NSLayoutConstraint *constraint = [self constraintEqualToAnchor:anchor constant:c];
    constraint->_relation = 1;
    return constraint;
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintLessThanOrEqualToAnchor:anchor constant:0.0];
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c {
    NSLayoutConstraint *constraint = [self constraintEqualToAnchor:anchor constant:c];
    constraint->_relation = -1;
    return constraint;
}

@end

@implementation NSLayoutXAxisAnchor
@end

@implementation NSLayoutYAxisAnchor
@end

@implementation NSLayoutDimension

- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c {
    NSLayoutConstraint *constraint = [[NSLayoutConstraint alloc] init];
    constraint->_firstView = _view;
    constraint->_firstKind = _kind;
    constraint->_constant = c;
    constraint->_multiplier = 1.0;
    constraint->_hasSecond = NO;
    constraint.priority = NSLayoutPriorityRequired;
    return constraint;
}

- (NSLayoutConstraint *)constraintGreaterThanOrEqualToConstant:(CGFloat)c {
    NSLayoutConstraint *constraint = [self constraintEqualToConstant:c];
    constraint->_relation = 1;
    return constraint;
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToConstant:(CGFloat)c {
    NSLayoutConstraint *constraint = [self constraintEqualToConstant:c];
    constraint->_relation = -1;
    return constraint;
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m {
    return [self constraintEqualToAnchor:anchor multiplier:m constant:0.0];
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c {
    NSLayoutConstraint *constraint = [self constraintEqualToAnchor:anchor constant:c];
    constraint->_multiplier = m;
    return constraint;
}

@end

@implementation NSView (NSLayoutAnchors)

- (NSLayoutXAxisAnchor *)_xAnchor:(_CRAnchorKind)kind {
    NSLayoutXAxisAnchor *a = [[NSLayoutXAxisAnchor alloc] init];
    a->_view = self;
    a->_kind = kind;
    return a;
}

- (NSLayoutYAxisAnchor *)_yAnchor:(_CRAnchorKind)kind {
    NSLayoutYAxisAnchor *a = [[NSLayoutYAxisAnchor alloc] init];
    a->_view = self;
    a->_kind = kind;
    return a;
}

- (NSLayoutDimension *)_dimAnchor:(_CRAnchorKind)kind {
    NSLayoutDimension *a = [[NSLayoutDimension alloc] init];
    a->_view = self;
    a->_kind = kind;
    return a;
}

- (NSLayoutXAxisAnchor *)leadingAnchor { return [self _xAnchor:_CRAnchorLeading]; }
- (NSLayoutXAxisAnchor *)trailingAnchor { return [self _xAnchor:_CRAnchorTrailing]; }
- (NSLayoutXAxisAnchor *)leftAnchor { return [self _xAnchor:_CRAnchorLeading]; }
- (NSLayoutXAxisAnchor *)rightAnchor { return [self _xAnchor:_CRAnchorTrailing]; }
- (NSLayoutYAxisAnchor *)topAnchor { return [self _yAnchor:_CRAnchorTop]; }
- (NSLayoutYAxisAnchor *)bottomAnchor { return [self _yAnchor:_CRAnchorBottom]; }
- (NSLayoutXAxisAnchor *)centerXAnchor { return [self _xAnchor:_CRAnchorCenterX]; }
- (NSLayoutYAxisAnchor *)centerYAnchor { return [self _yAnchor:_CRAnchorCenterY]; }
- (NSLayoutYAxisAnchor *)firstBaselineAnchor { return [self _yAnchor:_CRAnchorFirstBaseline]; }
- (NSLayoutYAxisAnchor *)lastBaselineAnchor { return [self _yAnchor:_CRAnchorCenterY]; }
- (NSLayoutDimension *)widthAnchor { return [self _dimAnchor:_CRAnchorWidth]; }
- (NSLayoutDimension *)heightAnchor { return [self _dimAnchor:_CRAnchorHeight]; }

- (id)safeAreaLayoutGuide {
    NSLayoutGuide *g = [[NSLayoutGuide alloc] init];
    g.owningView = self;
    return g;
}

@end

@implementation NSLayoutGuide

- (NSRect)frame {
    return _owningView ? _owningView.bounds : NSZeroRect;
}

- (NSLayoutXAxisAnchor *)leadingAnchor { return _owningView.leadingAnchor; }
- (NSLayoutXAxisAnchor *)trailingAnchor { return _owningView.trailingAnchor; }
- (NSLayoutYAxisAnchor *)topAnchor { return _owningView.topAnchor; }
- (NSLayoutYAxisAnchor *)bottomAnchor { return _owningView.bottomAnchor; }
- (NSLayoutDimension *)widthAnchor { return _owningView.widthAnchor; }
- (NSLayoutDimension *)heightAnchor { return _owningView.heightAnchor; }

@end
