/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_panel.h: the system's dialogs, for the shared panels (NSPanels.m). The panel objects, what they were asked for
 * and what they answer are the shared code's; the backend shows the dialog.
 */
#ifndef APEKITTEN_CRB_PANEL_H
#define APEKITTEN_CRB_PANEL_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class NSWindow;

/* Shows the dialog which saves (save) or opens a file and returns when it has been answered, or when the application
   terminates (NSModalResponseCancel then). directories (open only): a folder is chosen, one at a time. multiple (open
   only): any number of files. title and name (the suggested file name, save only) may be nil. parent may be nil: the
   active window then, if there is one. *paths gets the chosen items which have a path in the file system, in UTF-8;
   nil or empty if there are none. Returns NSModalResponseOK when something has been chosen. */
extern NSInteger _crb_panel_run_file_dialog(NSWindow *_Nullable parent, BOOL save, BOOL directories, BOOL multiple,
                                            NSString *_Nullable title, NSString *_Nullable name,
                                            NSArray<NSString *> *_Nullable *_Nonnull paths);

/* Shows the colour dialog, starting with the colour given (components 0...1). chosen is called once if a colour is
   accepted, during the call or later from the event loop, and not at all otherwise. */
extern void _crb_panel_show_color_dialog(double red, double green, double blue, double alpha, BOOL showsAlpha,
                                         void (^chosen)(double red, double green, double blue, double alpha));

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_PANEL_H */
