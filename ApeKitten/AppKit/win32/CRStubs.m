/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * STUBS: the parts of the backend which are not implemented on Windows yet (controls, containers, menus, toolbar,
 * tables, popovers, panels, pasteboard, dragging, workspace). A program links and runs; these parts show nothing and do
 * nothing. Replace a section with the real implementation and remove it from here.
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

/* ===== STUB: controls (buttons, popup, slider, text fields, spinner, box, segmented, color well, image view) ===== */

/* A check box keeps its state in the peer, where the control reads it (the alert's "do not show again") */
@interface _CRStubCheckPeer : _CRWin32View {
@public
    BOOL on;
}
@end
@implementation _CRStubCheckPeer
@end

void _crb_control_set_enabled(CRViewPeer peer, BOOL enabled) {}
void _crb_control_set_font(CRViewPeer peer, NSFont *font) {}

CRViewPeer _crb_button_create(void *view) { return _cr_win32_view_new(); }
CRViewPeer _crb_check_create(void *view, BOOL radio) {
    return (CRViewPeer)CFBridgingRetain([[_CRStubCheckPeer alloc] init]);
}
void _crb_button_perform_click(CRViewPeer peer) {}
void _crb_button_set_label(CRViewPeer peer, NSString *label) {}
void _crb_button_set_circular(CRViewPeer peer, BOOL circular) {}
void _crb_button_set_framed(CRViewPeer peer, BOOL framed) {}
void _crb_button_set_default(CRViewPeer peer, BOOL isDefault) {}
void _crb_button_set_content(CRViewPeer peer, NSImage *image, NSString *title) {}
void _crb_check_set_title(CRViewPeer peer, NSString *title) {}
BOOL _crb_check_is_on(CRViewPeer peer) { return ((__bridge _CRStubCheckPeer *)peer)->on; }
void _crb_check_set_on(CRViewPeer peer, BOOL radio, BOOL on, BOOL notify) {
    ((__bridge _CRStubCheckPeer *)peer)->on = on;
}
void _crb_radio_join(CRViewPeer peer, CRViewPeer leader) {}

CRViewPeer _crb_popup_create(void *view) { return _cr_win32_view_new(); }
NSInteger _crb_popup_selected(CRViewPeer peer) { return -1; }
void _crb_popup_add(CRViewPeer peer, NSString *title, BOOL first) {}
void _crb_popup_remove_all(CRViewPeer peer, NSUInteger count) {}
void _crb_popup_select(CRViewPeer peer, NSInteger index) {}

CRViewPeer _crb_slider_create(void *view) { return _cr_win32_view_new(); }
void _crb_slider_set_vertical(CRViewPeer peer, BOOL vertical) {}
void _crb_slider_set_range(CRViewPeer peer, double low, double high, double value) {}
void _crb_slider_set_value(CRViewPeer peer, double value) {}
double _crb_slider_value(CRViewPeer peer) { return 0.0; }

CRViewPeer _crb_label_create(void) { return _cr_win32_view_new(); }
CRViewPeer _crb_field_create(void *field) { return _cr_win32_view_new(); }
CRViewPeer _crb_search_field_create(void *field) { return _cr_win32_view_new(); }
void _crb_field_set_secure(CRViewPeer peer) {}
NSString *_crb_field_text(CRViewPeer peer, BOOL isLabel) { return @""; }
BOOL _crb_field_set_text(CRViewPeer peer, BOOL isLabel, NSString *text) { return NO; }
void _crb_label_set_wrap(CRViewPeer peer) {}
void _crb_field_set_alignment(CRViewPeer peer, BOOL isLabel, NSTextAlignment alignment) {}
NSString *_crb_field_placeholder(CRViewPeer peer) { return nil; }
void _crb_field_set_placeholder(CRViewPeer peer, NSString *placeholder) {}
NSString *_crb_search_field_placeholder(CRViewPeer peer) { return nil; }
void _crb_search_field_set_placeholder(CRViewPeer peer, NSString *placeholder) {}
void _crb_field_set_editable(CRViewPeer peer, BOOL editable) {}
int _crb_field_text_width(CRViewPeer peer) { return 0; }
void _crb_field_set_width(CRViewPeer peer, CRFieldWidth width) {}
void _crb_field_set_look(CRViewPeer peer, BOOL plain, BOOL inert, BOOL idleCell) {}
void _crb_field_release(CRViewPeer peer, void *field) {}

BOOL _crb_edit_validate(CRViewPeer peer, SEL action) { return NO; }
void _crb_edit_perform(CRViewPeer peer, SEL action) {}

BOOL _crb_field_is_in_table(CRViewPeer peer) { return NO; }
void _crb_cell_set_table_text(CRViewPeer peer) {}
void _crb_cell_enter(CRViewPeer peer, void *field) {}
void _crb_cell_leave(CRViewPeer peer, BOOL editable) {}
void _crb_cell_will_begin(CRViewPeer peer, NSTextField *field) {}
void _crb_cell_begin(CRViewPeer peer) {}
BOOL _crb_cell_end(CRViewPeer peer, void *field, BOOL wasEditing) { return NO; }

CRViewPeer _crb_spinner_create(void) {
    CRViewPeer peer = _cr_win32_view_new();
    _cr_win32_view(peer)->visible = NO;
    return peer;
}
void _crb_spinner_set_visible(CRViewPeer peer, BOOL visible) {}
void _crb_spinner_set_running(CRViewPeer peer, BOOL running) {}

CRViewPeer _crb_separator_create(void) { return _cr_win32_view_new(); }

/* (not a stub: the shared code depends on it) */
void _crb_box_replace_peer(CRViewPeer oldPeer, CRViewPeer newPeer, NSView *view, CRViewPeer parent, BOOL hidden,
                           int width, int height) {
    _crb_view_adopt(newPeer, (__bridge void *)view);
    _crb_view_set_size_request(newPeer, width > 0 ? width : -1, height > 0 ? height : -1);
    _crb_view_set_visible(newPeer, !hidden);
    _crb_view_remove_from_parent(oldPeer);
    if (parent) _crb_view_add_child(parent, newPeer);
    _crb_view_release(oldPeer, (__bridge void *)view);
}

CRViewPeer _crb_segmented_create(void) { return _cr_win32_view_new(); }
void _crb_segmented_set_count(CRViewPeer peer, NSSegmentedControl *control, NSInteger count, BOOL selectOne) {}
void _crb_segmented_release(CRViewPeer peer, void *control) {}
void _crb_segment_set_label(CRViewPeer peer, NSInteger segment, NSString *label) {}
BOOL _crb_segment_is_on(CRViewPeer peer, NSInteger segment) { return NO; }
void _crb_segment_set_on(CRViewPeer peer, NSInteger segment, BOOL on) {}
void _crb_segmented_keep_one(CRViewPeer peer, NSInteger segment) {}
void _crb_segmented_turn_off_others(CRViewPeer peer, NSInteger segment) {}
void _crb_segment_set_width(CRViewPeer peer, NSInteger segment, CGFloat width) {}
void _crb_segment_set_tooltip(CRViewPeer peer, NSInteger segment, NSString *toolTip) {}
BOOL _crb_segment_set_image(CRViewPeer peer, NSInteger segment, NSImage *image, NSString *label) { return NO; }
void _crb_segmented_refresh_images(CRViewPeer peer) {}
void _crb_segment_set_enabled(CRViewPeer peer, NSInteger segment, BOOL enabled) {}

CRViewPeer _crb_color_well_create(void *well) { return _cr_win32_view_new(); }
void _crb_color_well_set_color(CRViewPeer peer, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {}
BOOL _crb_color_well_color(CRViewPeer peer, CGFloat *red, CGFloat *green, CGFloat *blue, CGFloat *alpha) {
    return NO;
}

CRViewPeer _crb_image_view_create(NSView *view) { return _cr_win32_view_new(); }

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
