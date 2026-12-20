/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * STUBS: the parts of the backend which are not implemented on Windows yet (tab and text views, editing in table cells,
 * popovers, the about panel, dragging, workspace). A program links and runs; these parts show nothing and do nothing.
 * Replace a section with the real implementation and remove it from here.
 *
 * A `create` gives an empty peer which takes part in the layout (a size only if the program asks for one).
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../backend/_crb_app.h"
#import "../backend/_crb_container.h"
#import "../backend/_crb_control.h"
#import "../backend/_crb_popover.h"
#import "../backend/_crb_textview.h"
#import "../backend/_crb_toolbar.h"
#import "../backend/_crb_workspace.h"

#pragma clang diagnostic ignored "-Wunused-parameter"
#pragma clang diagnostic ignored "-Wnonnull" /* NULL for the popover which there is none of */

/* ===== STUB: tab view, text view ===== */

CRViewPeer _crb_tab_view_create(void) { return _cr_win32_view_new(); }
void _crb_tab_view_insert(CRViewPeer peer, CRViewPeer page, NSString *label, NSInteger index) {}
void _crb_tab_view_remove(CRViewPeer peer, NSInteger index) {}
NSInteger _crb_tab_view_selected(CRViewPeer peer) { return -1; }
void _crb_tab_view_select(CRViewPeer peer, NSInteger index) {}

CRViewPeer _crb_text_view_create(void) { return _cr_win32_view_new(); }
NSString *_crb_text_view_string(CRViewPeer peer) { return @""; }
void _crb_text_view_set_string(CRViewPeer peer, NSString *string) {}
void _crb_text_view_append(CRViewPeer peer, NSString *string, NSDictionary *attributes) {}
void _crb_text_view_set_editable(CRViewPeer peer, BOOL editable) {}
void _crb_text_view_scroll_to(CRViewPeer peer, NSInteger offset) {}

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

/* ===== STUB: popovers (there is none: the peer is NULL) ===== */

CRPopoverPeer _crb_popover_create(NSPopover *owner, CRViewPeer anchor, BOOL modal, BOOL animates, NSWindow *window) {
    return NULL;
}
void _crb_popover_destroy(CRPopoverPeer popover) {}
void _crb_popover_release(CRPopoverPeer popover) {}
CRViewPeer _crb_popover_anchor(CRPopoverPeer popover) { return NULL; }
void _crb_popover_set_content(CRPopoverPeer popover, CRViewPeer content) {}
void _crb_popover_set_modal(CRPopoverPeer popover, BOOL modal) {}
void _crb_popover_set_animates(CRPopoverPeer popover, BOOL animates) {}
void _crb_popover_set_side(CRPopoverPeer popover, CRPopoverSide side) {}
void _crb_popover_point_at(CRPopoverPeer popover, int x, int y, int width, int height) {}
void _crb_popover_popup(CRPopoverPeer popover) {}
void _crb_popover_popdown(CRPopoverPeer popover) {}
void _crb_popover_after_close(CRPopoverPeer popover) {}

/* ===== STUB: about panel, dragging, workspace ===== */

void _crb_app_show_about_panel(NSDictionary *options) {}

void _crb_view_register_drag_types(CRViewPeer peer, void *view, NSArray *types) {}
void _crb_view_unregister_drag_types(CRViewPeer peer) {}
void _crb_view_begin_drag(NSView *view, NSDraggingSession *session, NSArray<NSDraggingItem *> *items, NSEvent *event,
                          id source) {}

void _crb_workspace_open_url(NSString *url) {}
void _crb_workspace_show_items(NSArray<NSURL *> *urls) {}

#endif /* _WIN32 */
