/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_workspace.h: what the shared workspace code (NSWorkspace.m) asks of the system's shell. Opening and showing
 * return at once, their results are not reported; trashing is done when the call returns.
 */
#ifndef APEKITTEN_CRB_WORKSPACE_H
#define APEKITTEN_CRB_WORKSPACE_H

#import <Foundation/Foundation.h>

/* Opens an address (a web page, a file) in the program the system has for it. NO if that is known not to happen. */
extern BOOL _crb_workspace_open_url(NSString *_Nonnull url);
/* Shows the items in the file manager, selected in their folders where the system can do that. A URL which is not a
   file is opened, when there is no file among them. */
extern void _crb_workspace_show_items(NSArray<NSURL *> *_Nonnull urls);
/* Moves the file or folder at the absolute path to the system's trash (the Recycle Bin on Windows). Returns 0, with
   the place the item has there in *newPath (nil when it cannot be told), or an NSCocoaErrorDomain code of the values
   below, with the item left where it is. Never deletes. */
extern NSInteger _crb_workspace_trash_item(NSString *_Nonnull path, NSString *_Nullable *_Nonnull newPath);

enum {
    _CRTrashNoSuchFile = 4,           /* NSFileNoSuchFileError */
    _CRTrashUnsupportedScheme = 262,  /* NSFileReadUnsupportedSchemeError */
    _CRTrashFailed = 512,             /* NSFileWriteUnknownError */
    _CRTrashNoPermission = 513,       /* NSFileWriteNoPermissionError */
    _CRTrashReadOnlyVolume = 642,     /* NSFileWriteVolumeReadOnlyError */
    _CRTrashUnsupported = 3328,       /* NSFeatureUnsupportedError: the volume has no trash */
};

#endif /* APEKITTEN_CRB_WORKSPACE_H */
