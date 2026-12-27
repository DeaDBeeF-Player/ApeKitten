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

/* What -animator of a view or a window returns. The object itself if nothing of it can be animated. */
extern id _Nonnull _CRAnimatorOf(NSResponder<NSAnimatablePropertyContainer> *_Nonnull object);

/* For the setter of a property with an animation, after it has kept the value: the value came from somebody else than the
   animation, which ends. (An animation sees that by itself, before it sets its next value; only a value which is the
   same as that of the moment is not seen.) */
extern void _CRAnimationValueWasSet(id _Nonnull object, NSString *_Nonnull key);

/* Ends the animation of the property where it is, if there is one */
extern void _CRAnimationStop(id _Nonnull object, NSString *_Nonnull key);
extern BOOL _CRAnimationIsRunning(id _Nonnull object, NSString *_Nonnull key);

/* Whether ApeKitten's own controls and menus are to move: the setting of the system. (What a program sets through an
   animator is animated in any case.) A test has it one way or the other: 0 or 1; below 0, as at first: the system's. */
extern BOOL _CRAnimationsAreWanted(void);
extern void _CRAnimationsSetWanted(int wanted);

/* For tests: YES, and animations which begin from now on have no clock but -Step: one picture at this time (seconds, from
   any start) */
extern void _CRAnimationSetTestClock(BOOL test);
extern void _CRAnimationStep(double time);

#endif /* APEKITTEN_CRANIMATION_H */
