/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * STUBS: the parts of the backend which are not implemented on Windows yet (editing in table cells, dragging,
 * workspace). A program links and runs; these parts show nothing and do nothing.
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

/* ===== STUB: a text field as the cell of a table ===== */

BOOL _crb_field_is_in_table(CRViewPeer peer) { return NO; }
void _crb_cell_set_table_text(CRViewPeer peer) {}
void _crb_cell_enter(CRViewPeer peer, void *field) {}
void _crb_cell_leave(CRViewPeer peer, BOOL editable) {}
void _crb_cell_will_begin(CRViewPeer peer, NSTextField *field) {}
void _crb_cell_begin(CRViewPeer peer) {}
BOOL _crb_cell_end(CRViewPeer peer, void *field, BOOL wasEditing) { return NO; }

/* ===== STUB: dragging, workspace ===== */

void _crb_view_register_drag_types(CRViewPeer peer, void *view, NSArray *types) {}
void _crb_view_unregister_drag_types(CRViewPeer peer) {}
void _crb_view_begin_drag(NSView *view, NSDraggingSession *session, NSArray<NSDraggingItem *> *items, NSEvent *event,
                          id source) {}

void _crb_workspace_open_url(NSString *url) {}
void _crb_workspace_show_items(NSArray<NSURL *> *urls) {}

#endif /* _WIN32 */
