/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * STUBS: the parts of the backend which are not implemented on Windows yet (workspace). A program links and
 * runs; these parts show nothing and do nothing.
 * Replace a section with the real implementation and remove it from here.
 *
 * A `create` gives an empty peer which takes part in the layout (a size only if the program asks for one).
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../backend/_crb_control.h"
#import "../backend/_crb_toolbar.h"
#import "../backend/_crb_workspace.h"

#pragma clang diagnostic ignored "-Wunused-parameter"

/* ===== STUB: parts of the toolbar. Its items do not stretch; the sidebar button looks like any segment. ===== */

void _crb_toolbar_set_expands(CRViewPeer peer, BOOL horizontally) {}
void _crb_toolbar_style_sidebar_toggle(CRViewPeer peer) {}

/* ===== STUB: workspace ===== */

void _crb_workspace_open_url(NSString *url) {}
void _crb_workspace_show_items(NSArray<NSURL *> *urls) {}

#endif /* _WIN32 */
