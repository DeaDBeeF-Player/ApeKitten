/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_GTK_QUIET_PUMP_H
#define APEKITTEN_GTK_QUIET_PUMP_H

/* Runs the main loop until everything which the test has set off is done, at most for `steps` rounds with a sleep of
   `microseconds` after each. That is when no source of the main loop is ready (the main queue is one), nothing has been
   for a moment, no timer fires within the rest of the time (the frames of a window and of an animation are timers, too),
   and the X server has done what it was asked for and sent nothing. A timer which is due is waited for, so what a test
   sees after it is the same as after the whole time. Under a window manager it always takes the whole time.
   Not for what comes from elsewhere later: another process, a thread, dispatch_after(). For those wait for the condition
   itself, or for the whole time. (win32/quiet_pump.h is the same for Windows.) */
extern void cr_test_pump_steps_until_quiet(int steps, int microseconds);

/* Runs it for the whole time: for a check that nothing happens later, and for a wait whose limit is the number of steps */
extern void cr_test_pump_steps(int steps, int microseconds);

#endif /* APEKITTEN_GTK_QUIET_PUMP_H */
