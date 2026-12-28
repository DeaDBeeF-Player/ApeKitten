/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSANIMATIONCONTEXT_H
#define APEKITTEN_APPKIT_NSANIMATIONCONTEXT_H

#import <Foundation/Foundation.h>
#import <QuartzCore/CAMediaTimingFunction.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSString *NSAnimatablePropertyKey;

/* What NSView, NSWindow, NSLayoutConstraint and NSSplitViewItem have. A property set through the animator goes there step
   by step, if there is an animation for its name (a CABasicAnimation) and it is a CGFloat, a float, a point, a size or a rectangle; everything else which
   is sent to the animator goes to the object itself, at once. While it is on the way the property has the value of the
   moment, and that of the animator is the one it goes to. Setting it without the animator ends the animation.
   APEKITTEN STUB: animations of their own have only frame and alphaValue of a window, frame, frameOrigin and frameSize of a
   view, the constant of a constraint and collapsed of the item of a split view: for others see -animations and
   +defaultAnimationForKey:. */
@protocol NSAnimatablePropertyContainer
- (instancetype)animator;
/* By the names of the properties; they go before the ones of +defaultAnimationForKey: */
@property (nullable, copy) NSDictionary<NSAnimatablePropertyKey, id> *animations;
- (nullable id)animationForKey:(NSAnimatablePropertyKey)key;
+ (nullable id)defaultAnimationForKey:(NSAnimatablePropertyKey)key;
@end

/* How the animations are which begin while it is the current one. Groups can be nested: one starts with the values of
   the group around it, and that one is complete only after it. For the main thread; what is set through an animator on
   another one is set at once. */
@interface NSAnimationContext : NSObject
/* Seconds, 0.25 at first; for the animations which have none of their own. 0: the properties are set at once, and the
   completion comes later. */
@property (nonatomic, assign) NSTimeInterval duration;
/* Goes before those which the animations have. nil: theirs, and an even pace for one without. */
@property (nullable, nonatomic, strong) CAMediaTimingFunction *timingFunction;
/* Called after the last animation of the group has ended, in whatever way.
   APEKITTEN STUB: without an animation it is called at the end of the group, before that returns (AppKit: later) */
@property (nullable, nonatomic, copy) void (^completionHandler)(void);
/* APEKITTEN STUB: is kept and does nothing: only what is set through an animator is animated */
@property (nonatomic, assign) BOOL allowsImplicitAnimation;
/* APEKITTEN STUB: outside of a group it is always the same object, which has no completion and keeps what is set to it */
@property (class, readonly, strong) NSAnimationContext *currentContext;
+ (void)beginGrouping;
+ (void)endGrouping;
+ (void)runAnimationGroup:(void (^)(NSAnimationContext *context))changes
        completionHandler:(nullable void (^)(void))completionHandler;
+ (void)runAnimationGroup:(void (^)(NSAnimationContext *context))changes;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSANIMATIONCONTEXT_H */
