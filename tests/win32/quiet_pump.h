/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_TEST_QUIET_PUMP_H
#define APEKITTEN_TEST_QUIET_PUMP_H

/* Runs the main loop until everything which the test has set off is done, at most `most` milliseconds. That is when no
   message is left, the blocks which were in the main queue have run, no timer of the program fires within the rest of
   the time, and nothing has come for a moment after that. A timer which is due is waited for, so what a test sees
   after it is the same as after the whole time.
   Not for what comes from elsewhere later: another process, a thread, dispatch_after(). For those wait for the
   condition itself, or for a time (_CRPlatformPumpMainLoop). */
extern void cr_test_pump_until_quiet(unsigned int most);

/* Runs it for the whole time (runtime/dispatch_win32_bridge.c): for a test in which the time itself counts */
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

/* Before the first timer is set: from now on the timers of the program are known */
extern void cr_test_watch_timers(void);

#endif /* APEKITTEN_TEST_QUIET_PUMP_H */
