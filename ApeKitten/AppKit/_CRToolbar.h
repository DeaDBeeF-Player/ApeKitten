/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRToolbar.h: what the shared toolbar code (NSToolbar.m) offers to the backend. No toolkit header and no toolkit type
 * here: what the code needs from the toolkit is in backend/_crb_toolbar.h.
 */
#ifndef APEKITTEN_CRTOOLBAR_H
#define APEKITTEN_CRTOOLBAR_H

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/* The view which shows the toolbar: the items the delegate gives, laid out in a row, for a window to put above its
   content. nil when there is nothing to show. retainedItems gets what has to stay alive as long as the view is shown,
   the view included. */
extern NSView *_Nullable _CRToolbarCreateView(NSToolbar *_Nullable toolbar, NSMutableArray *_Nullable retainedItems);

/* Whether the view is in a toolbar, which Tab passes over (not a button which selects its item: it is like a tab) */
extern BOOL _CRToolbarKeepsFromTab(NSView *view);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRTOOLBAR_H */
