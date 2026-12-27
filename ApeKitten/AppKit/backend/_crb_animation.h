/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_animation.h: the clock of the animations (NSAnimationContext.m). The shared code knows what changes and how far it
 * is; the backend says when the next picture is due.
 */
#ifndef APEKITTEN_CRB_ANIMATION_H
#define APEKITTEN_CRB_ANIMATION_H

#include "CRWindowPeer.h"

/* From now on calls _CRAnimationFrame(data) from the event loop, before each picture of the window is drawn, about as often
   as the screen shows one. window NULL, or one which is not shown or has gone: the calls come as well, from a timer. Never
   called from inside of this function. The result is for _crb_frames_stop, which may be called from _CRAnimationFrame. */
extern void *_Nonnull _crb_frames_start(CRWindowPeer _Nullable window, void *_Nonnull data);
extern void _crb_frames_stop(void *_Nonnull frames);

/* NO: the user has told the system that nothing is to move. It is asked every time: the user can change it. */
extern BOOL _crb_animations_wanted(void);

/* What the backend calls. time: seconds of CACurrentMediaTime(). */
extern void _CRAnimationFrame(void *_Nonnull data, double time);

#endif /* APEKITTEN_CRB_ANIMATION_H */
