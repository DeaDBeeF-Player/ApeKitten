/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_workspace.h: what the shared workspace code (NSWorkspace.m) asks of the system's shell. Both calls return at
 * once; their results are not reported.
 */
#ifndef APEKITTEN_CRB_WORKSPACE_H
#define APEKITTEN_CRB_WORKSPACE_H

#import <Foundation/Foundation.h>

/* Opens an address (a web page, a file) in the program the system has for it */
extern void _crb_workspace_open_url(NSString *_Nonnull url);
/* Shows the items in the file manager, selected in their folders where the system can do that. A URL which is not a
   file is opened, when there is no file among them. */
extern void _crb_workspace_show_items(NSArray<NSURL *> *_Nonnull urls);

#endif /* APEKITTEN_CRB_WORKSPACE_H */
