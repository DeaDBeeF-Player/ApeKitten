/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_app.h: what the shared application code (NSApplication.m) asks of the toolkit. Launching, terminating and the
 * delegate are the shared code's; the backend has the event loop. While a loop of the backend runs (that of -run or one
 * which waits for the user), the system's request to end the program goes to _CRApplicationTerminateSignal (_CRWindow.h).
 */
#ifndef APEKITTEN_CRB_APP_H
#define APEKITTEN_CRB_APP_H

#import <Foundation/Foundation.h>

/* Once, when the application object is made: starts the toolkit, with its defaults for a program, and makes the main
   dispatch queue run in its loop. NO if there is no display. */
extern BOOL _crb_app_init(void);
/* The user interface begins at the right: the language is written from right to left */
extern BOOL _crb_app_is_right_to_left(void);
/* The event loop of -run: returns after _crb_app_stop */
extern void _crb_app_run(void);
extern BOOL _crb_app_is_running(void);
/* Ends the loop of -run, and those nested in it which wait for the user */
extern void _crb_app_stop(void);
/* Around the loop of a modal session, which the shared code runs with _crb_app_modal_wait: the system's request to end
   the program is handled in between */
extern void _crb_app_modal_begin(void);
extern void _crb_app_modal_end(void);
/* Waits for something to happen and handles it; NO if the event loop cannot go on */
extern BOOL _crb_app_modal_wait(void);
/* Makes _crb_app_modal_wait return */
extern void _crb_app_modal_wake(void);
/* A window of the program is the active one of the desktop: also a panel of the toolkit or a popover, which are no NSWindow */
extern BOOL _crb_app_is_active(void);
/* Calls the block from the event loop, once, when the events before it have been handled */
extern void _crb_app_perform_when_idle(void (^_Nonnull block)(void));
/* The standard About panel, with the options of -orderFrontStandardAboutPanelWithOptions: ("ApplicationIcon", an
   NSImage, is there when the application has an icon; without it the panel shows the program's own icon, if any) */
extern void _crb_app_show_about_panel(NSDictionary *_Nullable options);
/* Debugging aids (docs/DEBUGGING.md), at the start of -run */
extern void _crb_app_debug_install(void);

#endif /* APEKITTEN_CRB_APP_H */
