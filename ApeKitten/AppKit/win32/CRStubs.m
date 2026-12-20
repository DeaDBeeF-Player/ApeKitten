/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * STUBS: the parts of the backend which are not implemented on Windows yet (containers, menus, toolbar, tables and
 * their cells, popovers, panels, pasteboard, dragging, workspace). A program links and runs; these parts show nothing
 * and do nothing. Replace a section with the real implementation and remove it from here.
 *
 * A `create` gives an empty peer which takes part in the layout (a size only if the program asks for one).
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../backend/_crb_app.h"
#import "../backend/_crb_container.h"
#import "../backend/_crb_control.h"
#import "../backend/_crb_menu.h"
#import "../backend/_crb_panel.h"
#import "../backend/_crb_pasteboard.h"
#import "../backend/_crb_popover.h"
#import "../backend/_crb_table.h"
#import "../backend/_crb_textview.h"
#import "../backend/_crb_toolbar.h"
#import "../backend/_crb_workspace.h"

#pragma clang diagnostic ignored "-Wunused-parameter"
#pragma clang diagnostic ignored "-Wnonnull" /* NULL for the popover which there is none of */

/* ===== STUB: containers (scroll view, tab view, text view) ===== */

CRViewPeer _crb_scroll_view_create(void) { return _cr_win32_view_new(); }
void _crb_scroll_view_set_content(CRViewPeer peer, CRViewPeer content) {}
void _crb_scroll_view_set_scrollers(CRViewPeer peer, BOOL horizontal, BOOL vertical) {}
void _crb_scroll_view_set_border(CRViewPeer peer, BOOL border) {}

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

/* ===== STUB: menus and toolbar ===== */

void _crb_window_set_menu(CRWindowPeer peer, NSMenu *menu) {}
void _crb_window_set_toolbar_visible(CRWindowPeer peer, BOOL visible) {}
CGFloat _crb_window_chrome_height(CRWindowPeer peer) { return 0.0; }

void _crb_menu_popup(NSMenu *menu, NSView *view, const NSPoint *at) {}
NSString *_crb_menu_program_name(void) { return nil; }

void _crb_toolbar_set_expands(CRViewPeer peer, BOOL horizontally) {}
void _crb_toolbar_style_sidebar_toggle(CRViewPeer peer) {}
void _crb_toolbar_style_button(CRViewPeer peer) {}
BOOL _crb_toolbar_button_set_picture(CRViewPeer peer, NSImage *image, NSString *label) { return NO; }
void _crb_toolbar_button_selects(CRViewPeer peer, NSToolbar *toolbar, NSString *identifier) {}
void _crb_toolbar_item_set_selected(CRViewPeer peer, BOOL selected) {}

/* ===== STUB: tables and outline views ===== */

CRViewPeer _crb_table_create(void *table, BOOL outline) { return _cr_win32_view_new(); }
void _crb_table_release(CRViewPeer peer, void *table) {}
BOOL _crb_table_has_list(CRViewPeer peer) { return NO; }
void _crb_table_set_columns(CRViewPeer peer, const CRTableColumnLayout *columns, NSUInteger count) {}
void _crb_table_apply_columns(CRViewPeer peer) {}
void _crb_table_set_header(CRViewPeer peer, NSArray<NSString *> *titles) {}
void _crb_table_remove_rows(CRViewPeer peer) {}
void _crb_table_add_rows(CRViewPeer peer, NSInteger count) {}
NSInteger _crb_table_row_count(CRViewPeer peer) { return 0; }
NSInteger _crb_table_cell_count(CRViewPeer peer, NSInteger row) { return 0; }
void _crb_table_set_cell_text(CRViewPeer peer, NSInteger row, NSInteger cell, NSString *text, NSFont *font) {}
void _crb_table_set_striped(CRViewPeer peer, BOOL striped) {}
void _crb_table_set_source_list(CRViewPeer peer, BOOL sourceList) {}
void _crb_table_set_allows_multiple(CRViewPeer peer, BOOL multiple) {}
NSInteger _crb_table_selected_row(CRViewPeer peer) { return -1; }
NSIndexSet *_crb_table_selected_rows(CRViewPeer peer) { return [NSIndexSet indexSet]; }
void _crb_table_select_rows(CRViewPeer peer, NSIndexSet *rows, BOOL extend) {}
void _crb_table_deselect_all(CRViewPeer peer) {}
void _crb_table_scroll_row_to_visible(CRViewPeer peer, NSInteger row) {}
NSInteger _crb_table_row_for_view(CRViewPeer peer, CRViewPeer view) { return -1; }
NSInteger _crb_table_row_at_point(CRViewPeer peer, double x, double y) { return -1; }
NSInteger _crb_table_row_at_list_y(CRViewPeer peer, double y) { return -1; }
BOOL _crb_table_locate_point(CRViewPeer peer, double x, double y, NSInteger *row, CGFloat *fraction, BOOL *above) {
    return NO;
}
BOOL _crb_table_row_frame(CRViewPeer peer, NSInteger row, NSRect *frame) { return NO; }
NSImage *_crb_table_row_picture(CRViewPeer peer, NSInteger row, NSSize size) { return nil; }
BOOL _crb_table_mark_drop(CRViewPeer peer, NSInteger row, CRTableDrop kind, BOOL show) { return NO; }
CRViewPeer _crb_table_cell_view_create(void) { return _cr_win32_view_new(); }
void _crb_table_cell_view_add(CRViewPeer cell, CRViewPeer child, BOOL isImage, NSSize size) {}

/* A text field as the cell of a table */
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

/* ===== STUB: panels, pasteboard, dragging, workspace ===== */

void _crb_app_show_about_panel(NSDictionary *options) {}

NSInteger _crb_panel_run_file_dialog(NSWindow *parent, BOOL save, BOOL directories, BOOL multiple, NSString *title,
                                     NSString *name, NSArray<NSString *> **paths) {
    *paths = nil;
    return NSModalResponseCancel;
}
void _crb_panel_show_color_dialog(double red, double green, double blue, double alpha, BOOL showsAlpha,
                                  void (^chosen)(double red, double green, double blue, double alpha)) {}

void _crb_pasteboard_set_text(const char *utf8) {}

void _crb_view_register_drag_types(CRViewPeer peer, void *view, NSArray *types) {}
void _crb_view_unregister_drag_types(CRViewPeer peer) {}
void _crb_view_begin_drag(NSView *view, NSDraggingSession *session, NSArray<NSDraggingItem *> *items, NSEvent *event,
                          id source) {}

void _crb_workspace_open_url(NSString *url) {}
void _crb_workspace_show_items(NSArray<NSURL *> *urls) {}

#endif /* _WIN32 */
