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
#import <AppKit/NSPanels.h>
#import "CRWindowPeer.h"
#import "../_CRColorModel.h"

NS_ASSUME_NONNULL_BEGIN

@class NSWindow;

/* What a file panel (NSSavePanel, NSOpenPanel) asks for, worked out by the shared code (the title, the start
   folder and so on) and handed to the backend, which shows the dialog */
@interface _CRFileDialogRequest : NSObject
@property (nonatomic) BOOL save;
/* open only: folders are chosen (no files: the panel has canChooseDirectories and not canChooseFiles; a panel which
   can choose both shows a file dialog, as no toolkit's dialog picks files and folders together) */
@property (nonatomic) BOOL directories;
/* open only: any number of files, or of folders when directories is set */
@property (nonatomic) BOOL multiple;
/* the title of the dialog: never empty (the panel's title, else its message, else "Open"/"Save"/"Select Folder") */
@property (nonatomic, copy) NSString *title;
/* the text above the file list, where the system has room for it (nil if none, or if it is the title) */
@property (nonatomic, copy, nullable) NSString *message;
/* the label of the accept button, without mnemonics (nil: the system's "Open"/"Save") */
@property (nonatomic, copy, nullable) NSString *prompt;
/* save only: the suggested file name */
@property (nonatomic, copy, nullable) NSString *name;
/* the folder to start in, a path in UTF-8: the panel's directoryURL, else the folder of the last accepted dialog; nil
   when there is neither (the backend picks: the home folder, or the system's own last folder) */
@property (nonatomic, copy, nullable) NSString *directory;
/* files only: the extensions which can be chosen (lower case, no dot), for the list of files; empty: any file. When
   saving, the backend adds none of them to the name itself: that is for savedPath. */
@property (nonatomic, copy) NSArray<NSString *> *extensions;
@property (nonatomic) BOOL canCreateDirectories;
/* save only: the path which is saved to when the dialog answers with this one (an extension may be added) */
@property (nonatomic, copy, nullable) NSString * (^savedPath)(NSString *path);
/* save only: whether the dialog may end with this path. Asks the user when the file which is saved to exists. For a
   dialog which asks nothing itself and can stay open when the answer is NO; it calls this before it closes. Another one
   asks before the file with the path it answers with is replaced; the shared code then asks about the path with an
   extension added, and shows the dialog again when the answer is NO. */
@property (nonatomic, copy, nullable) BOOL (^mayEndWithPath)(NSString *path);
@end

/* The request of a panel as it is now (the shared code's; also the hook of the tests), and the steps of a save panel,
   which tests replace */
@interface NSSavePanel (_CRFileDialog)
- (_CRFileDialogRequest *)_cr_fileDialogRequest;
- (NSInteger)_cr_runDialog:(_CRFileDialogRequest *)request
                 forWindow:(nullable NSWindow *)window
                     paths:(NSArray<NSString *> *_Nullable *_Nonnull)paths;
/* Whether the user agrees to replace the file */
- (BOOL)_cr_askToReplace:(NSString *)path;
@end

/* The name which is saved to when the user gave this one. extensions: the allowed ones, the first is added to a name
   which has none of them (in any case); empty: any name. othersAllowed: another extension which the system knows is
   kept. */
extern NSString *_CRSavedFileName(NSString *name, NSArray<NSString *> *extensions, BOOL othersAllowed);

/* Whether the system knows files with this extension (no dot) */
extern BOOL _crb_panel_knows_extension(NSString *extension);

/* The answer of an open panel's dialog, as the panel keeps it (-URL, -URLs); also the hook of the tests */
@interface NSOpenPanel (_CRFileDialog)
- (void)_cr_takeChosenPaths:(NSArray<NSString *> *)paths;
@end

/* Shows the dialog which saves or opens (request) and returns when it has been answered, or when the application
   terminates (NSModalResponseCancel then). parent may be nil: the active window then, if there is one. *paths gets the
   chosen items which have a path in the file system, in UTF-8; nil or empty if there are none. Returns
   NSModalResponseOK when something has been chosen. */
extern NSInteger _crb_panel_run_file_dialog(NSWindow *_Nullable parent, _CRFileDialogRequest *request,
                                            NSArray<NSString *> *_Nullable *_Nonnull paths);

/* The eyedropper of the colour panel: the user picks the colour of a place on the screen. YES if the system lets a program do that. When
   the answer is not known yet it is NO, and later is called from the event loop when it turns out to be YES. */
extern BOOL _crb_eyedropper_available(void (^_Nullable later)(void));
/* Starts it, for the window which gets the keys back afterwards. done is called once: with the colour, or with NO when
   the user cancelled it (Escape, another program) or it was not possible. */
extern void _crb_eyedropper_start(CRWindowPeer owner, void (^done)(BOOL picked, _CRColorRGB rgb));
/* Ends it, if it is going on (done is called with NO) */
extern void _crb_eyedropper_cancel(void);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_PANEL_H */
