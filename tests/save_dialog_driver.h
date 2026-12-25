/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What test_save_panel.m needs to answer the save dialog of the system: save_dialog_driver_gtk.m (GTK 3 and 4) and
 * win32/save_dialog_driver.m. The windows are those of this program which are on the screen; NULL if there is none.
 */
#ifndef APEKITTEN_SAVE_DIALOG_DRIVER_H
#define APEKITTEN_SAVE_DIALOG_DRIVER_H

#import <Cocoa/Cocoa.h>

/* The save dialog */
extern void *sd_dialog(void);
/* Presses its button "Save" or "Cancel" */
extern void sd_answer_dialog(void *dialog, BOOL save);
/* Whether the dialog asks itself before it replaces the file with the name as it was typed */
extern BOOL sd_dialog_asks(void);

/* The question whether a file is replaced: the save panel's (an NSAlert), or the toolkit's own */
extern void *sd_question(void);
/* As far as it can be seen: whether it is about the file with this name and belongs to the dialog */
extern BOOL sd_question_fits(void *question, NSString *name);
extern void sd_answer_question(void *question, BOOL replace);

/* Closes whatever is open, when a test went wrong */
extern void sd_give_up(void);

#endif
