/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRAnimation.h: the running animations of properties (NSAnimationContext.m), for the views and windows which have them
 * and for tests.
 */
#ifndef APEKITTEN_CRANIMATION_H
#define APEKITTEN_CRANIMATION_H

#import <AppKit/AppKit.h>

/* What -animator of a view, a window, a constraint or the item of a split view returns */
extern id _Nonnull _CRAnimatorOf(NSObject<NSAnimatablePropertyContainer> *_Nonnull object);

/* What an animation asks of the object. NSObject has the answers for a property of its own: by key-value coding; it is
   compared before each step to see whether somebody else has set it; and it is animated whether it shows or not. */
@interface NSObject (CRAnimatedValues)
- (nullable id)_crAnimatedValueForKey:(nonnull NSString *)key;
- (void)_crSetAnimatedValue:(nullable id)value forKey:(nonnull NSString *)key;
/* YES for a frame and the like: the toolkit or the layout can make it another one than it was set to, and later, so it is
   not compared; each other setter calls _CRAnimationValueWasSet instead. Its steps are whole points, as in AppKit. */
- (BOOL)_crTellsOfNewValueForKey:(nonnull NSString *)key;
/* NO: there is nothing to see of it. The property is set at once then, and the completion comes later. */
- (BOOL)_crShowsAnimationOfKey:(nonnull NSString *)key;
/* The property is on its way from now on, or no longer: YES before the first step (again when it gets another target), NO
   before the last one, or after the animation was ended in another way. to: where it goes; nil with NO. */
- (void)_crAnimationOfKey:(nonnull NSString *)key goesTo:(nullable id)to;
@end

@interface NSLayoutConstraint (CRAnimation)
/* The window whose layout it is a part of, nil: none */
- (nullable NSWindow *)_crWindow;
@end

/* The value of its animation of "collapsed" is how much of the pane is outside of the split view, 0 to 1 */
@interface NSSplitViewItem (CRAnimation)
/* The one its pane is in, nil: none */
- (nullable NSWindow *)_crWindow;
@end

/* Animates a property which is not set through an animator: outside of all groups, from the value it has */
extern void _CRAnimate(NSObject *_Nonnull object, NSString *_Nonnull key, id _Nonnull value, double duration,
                       CAMediaTimingFunction *_Nullable timing);

/* Ends the animation of the property now, with the value it goes to, or with the one it has. Unlike with _CRAnimationStop the
   completion is called later, from the clock: for a setter which may not call the program. */
extern void _CRAnimationEnd(id _Nonnull object, NSString *_Nonnull key, BOOL atTarget);

/* For the setter of a property with an animation, after it has kept the value: the value came from somebody else than the
   animation, which ends. (An animation sees that by itself, before it sets its next value; only a value which is the
   same as that of the moment is not seen.) */
extern void _CRAnimationValueWasSet(id _Nonnull object, NSString *_Nonnull key);

/* Ends the animation of the property where it is, if there is one */
extern void _CRAnimationStop(id _Nonnull object, NSString *_Nonnull key);
extern BOOL _CRAnimationIsRunning(id _Nonnull object, NSString *_Nonnull key);

/* Whether anything is to move: the setting of the system. What is set through an animator is set at once without it. A test
   has it one way or the other: 0 or 1; below 0, as at first: the system's. */
extern BOOL _CRAnimationsAreWanted(void);
extern void _CRAnimationsSetWanted(int wanted);

/* For tests: YES, and animations which begin from now on have no clock but -Step: one picture at this time (seconds, from
   any start) */
extern void _CRAnimationSetTestClock(BOOL test);
extern void _CRAnimationStep(double time);

#endif /* APEKITTEN_CRANIMATION_H */
