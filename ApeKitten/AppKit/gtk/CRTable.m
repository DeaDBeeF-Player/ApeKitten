/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The list of a table or an outline on GTK (backend/_crb_table.h), for both versions: a box with a header strip and a
   GtkListBox. The editing of its cell fields is in CRTextField.m. */

#import "_cr_internal_gtk.h"
#import "../_CRTables.h"
#import <pango/pangocairo.h>
#import <stdlib.h>

typedef struct {
    void *view;          /* the NSTableView, unretained; NULL once it is gone */
    BOOL outline;
    GtkWidget *headerBox; /* weak, as the two below */
    GtkWidget *headerSep;
    GtkWidget *headerStrip; /* holds headerBox without taking its width */
    GtkWidget *listBox;
    CRTableColumnLayout *columns;
    NSUInteger columnCount;
    CRTableGeometry geometry;
    gulong adjustmentHandler;
    GtkAdjustment *adjustment; /* of the scroll view the table is in, referenced */
} _CRTablePeer;

static _CRTablePeer *_cr_table_data(CRViewPeer peer) {
    return peer ? g_object_get_data(G_OBJECT(peer), "cr-table") : NULL;
}

static GtkWidget *_cr_table_list(CRViewPeer peer) {
    _CRTablePeer *t = _cr_table_data(peer);
    return t ? t->listBox : NULL;
}

static NSTableView *_cr_table_view(_CRTablePeer *t) {
    return (__bridge NSTableView *)t->view;
}

static void _cr_table_data_free(gpointer data) {
    _CRTablePeer *t = data;
    if (t->headerBox) g_clear_weak_pointer(&t->headerBox);
    if (t->headerSep) g_clear_weak_pointer(&t->headerSep);
    if (t->listBox) g_clear_weak_pointer(&t->listBox);
    if (t->headerStrip) g_clear_weak_pointer(&t->headerStrip);
    if (t->adjustment) {
        g_signal_handler_disconnect(t->adjustment, t->adjustmentHandler);
        g_clear_object(&t->adjustment);
    }
    g_free(t->columns);
    g_free(t);
}

/* --- What the widgets report --- */

static void _cr_table_drag_begin_cb(GtkGestureDrag *g, double x, double y, gpointer ud) {
    (void)g; (void)x;
    [(__bridge NSTableView *)ud _dndPressedAtY:y];
}

static void _cr_table_drag_update_cb(GtkGestureDrag *g, double dx, double dy, gpointer ud) {
    (void)g;
    [(__bridge NSTableView *)ud _dndMovedByX:dx y:dy];
}

static void _cr_listbox_row_selected_cb(GtkListBox *box, GtkListBoxRow *row, gpointer user_data) {
    (void)row;
    /* a change made in several steps (unselect all, select the rows) is announced once, at its end */
    if (g_object_get_data(G_OBJECT(box), "cr-selection-quiet")) return;
    [(__bridge NSTableView *)user_data _peerSelectionChanged];
}

static void _cr_listbox_row_activated_cb(GtkListBox *box, GtkListBoxRow *row, gpointer user_data) {
    (void)box; (void)row;
    [(__bridge NSTableView *)user_data _peerRowActivated];
}

static void _cr_outline_disclosure_cb(GtkWidget *button, gpointer user_data) {
    int tag = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button), "cr-row"));
    if (tag > 0) [(__bridge NSTableView *)user_data _peerDisclosureClickedForRow:tag - 1];
}

/* Selection by mouse in a table that allows several rows: the table says what a click selects (-_peerSelectionFor...).
   GTK's own handling adds rows. It runs first, so the wanted selection is applied from the main loop right after. */
typedef struct {
    GtkWidget *peer;
    void *rows; /* NSIndexSet, retained */
} _CRSelectionFix;

static gboolean _cr_selection_fix_cb(gpointer data) {
    _CRSelectionFix *fix = data;
    NSIndexSet *rows = (__bridge_transfer NSIndexSet *)fix->rows;
    _CRTablePeer *t = _cr_table_data(fix->peer);
    if (t && t->view && t->listBox) [_cr_table_view(t) _peerApplyClickSelection:rows];
    g_object_unref(fix->peer);
    g_free(fix);
    return G_SOURCE_REMOVE;
}

/* GtkListBox changes the selection when the button is released, so the wanted selection is applied from the release
   (before GTK's own handler runs, the idle comes after it). Doing it on the press worked only for a click so quick that
   press and release were handled in the same main loop iteration: GTK's own selection then won for a real click. The
   row is the one that was pressed. */
static void _cr_table_apply_click(GtkListBox *box, int index, GdkModifierType state, void *view) {
    GtkWidget *peer = gtk_widget_get_parent(GTK_WIDGET(box));
    if (!peer) return;
    NSEventModifierFlags flags = 0;
    if (state & GDK_SHIFT_MASK) flags |= NSEventModifierFlagShift;
    if (state & (GDK_CONTROL_MASK | GDK_META_MASK)) flags |= NSEventModifierFlagCommand;
    NSIndexSet *rows = [(__bridge NSTableView *)view _peerSelectionForClickOnRow:index modifiers:flags];
    _CRSelectionFix *fix = g_new0(_CRSelectionFix, 1);
    fix->peer = g_object_ref(peer);
    fix->rows = (__bridge_retained void *)rows;
    g_idle_add(_cr_selection_fix_cb, fix);
}

/* The other buttons (a context menu takes the release) are applied at once, as before */
static void _cr_table_pressed_cb(GtkGestureClick *g, int n, double x, double y, gpointer ud) {
    (void)n; (void)x;
    GtkListBox *box = GTK_LIST_BOX(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(g)));
    GtkListBoxRow *row = gtk_list_box_get_row_at_y(box, (int)y);
    g_object_set_data(G_OBJECT(box), "cr-press-row", GINT_TO_POINTER(row ? gtk_list_box_row_get_index(row) + 1 : 0));
    if (!row || gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(g)) <= GDK_BUTTON_PRIMARY) return;
    g_object_set_data(G_OBJECT(box), "cr-press-row", NULL);
    GdkModifierType state = _cr_gtk_current_state(GTK_EVENT_CONTROLLER(g));
    _cr_table_apply_click(box, gtk_list_box_row_get_index(row), state, ud);
}

static void _cr_table_released_cb(GtkGestureClick *g, int n, double x, double y, gpointer ud) {
    (void)n; (void)x; (void)y;
    GtkListBox *box = GTK_LIST_BOX(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(g)));
    int pressed = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(box), "cr-press-row"));
    g_object_set_data(G_OBJECT(box), "cr-press-row", NULL);
    if (pressed <= 0) return;
    GdkModifierType state = _cr_gtk_current_state(GTK_EVENT_CONTROLLER(g));
    _cr_table_apply_click(box, pressed - 1, state, ud);
}

/* --- The visible width ---
   In a scroll view it is the page of the scroll view's adjustment (the table may be wider and scroll sideways),
   anywhere else the width the table is given. */

static void _cr_table_report_width(GtkWidget *peer, int width) {
    _CRTablePeer *t = _cr_table_data(peer);
    if (!t || !t->view) return;
    if (t->adjustment && gtk_adjustment_get_page_size(t->adjustment) > 1) {
        width = (int)gtk_adjustment_get_page_size(t->adjustment);
    }
    [_cr_table_view(t) _peerVisibleWidthChanged:width];
}

static void _cr_table_adjustment_cb(GtkAdjustment *adjustment, gpointer peer) {
    _cr_table_report_width(peer, (int)gtk_adjustment_get_page_size(adjustment));
}

static void _cr_table_width_cb(GtkWidget *peer, int width) {
    _CRTablePeer *t = _cr_table_data(peer);
    if (!t) return;
    GtkWidget *parent = gtk_widget_get_parent(peer);
    GtkAdjustment *adjustment = parent && GTK_IS_VIEWPORT(parent)
        ? gtk_scrollable_get_hadjustment(GTK_SCROLLABLE(parent)) : NULL;
    if (adjustment != t->adjustment) {
        if (t->adjustment) {
            g_signal_handler_disconnect(t->adjustment, t->adjustmentHandler);
            g_clear_object(&t->adjustment);
        }
        if (adjustment) {
            t->adjustment = g_object_ref(adjustment);
            t->adjustmentHandler = g_signal_connect(adjustment, "changed", G_CALLBACK(_cr_table_adjustment_cb), peer);
        }
    }
    _cr_table_report_width(peer, width);
}

static const CRGtkWidthFunc _cr_table_width_func = _cr_table_width_cb;

/* A list takes the keyboard focus on a row */
BOOL _CRTableGrabFocus(GtkWidget *peer) {
    GtkWidget *list = _cr_table_list(peer);
    if (!list) return NO;
    GtkListBoxRow *row = gtk_list_box_get_selected_row(GTK_LIST_BOX(list));
    if (!row) row = gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), 0);
    if (row) {
        gtk_widget_grab_focus(GTK_WIDGET(row));
    } else {
        _cr_gtk_set_focusable(list, TRUE);
        gtk_widget_grab_focus(list);
    }
    return YES;
}

/* --- Life --- */

CRViewPeer _crb_table_create(void *view, BOOL outline) {
    _CRTablePeer *t = g_new0(_CRTablePeer, 1);
    t->view = view;
    t->outline = outline;

    GtkWidget *vbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_widget_set_hexpand(vbox, TRUE);
    gtk_widget_set_vexpand(vbox, TRUE);
    g_object_set_data_full(G_OBJECT(vbox), "cr-table", t, _cr_table_data_free);
    _cr_gtk_add_class(vbox, "cr-table-view");

    /* The header lies over a spacer of its height (28 with the separator, as AppKit's), so that the widths of its
       titles do not keep the table from getting narrower: the columns follow the table */
    t->headerStrip = gtk_overlay_new();
    g_object_add_weak_pointer(G_OBJECT(t->headerStrip), (gpointer *)&t->headerStrip);
    GtkWidget *spacer = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_widget_set_size_request(spacer, -1, 27);
    _cr_gtk_overlay_set_main(t->headerStrip, spacer);
    t->headerBox = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    g_object_add_weak_pointer(G_OBJECT(t->headerBox), (gpointer *)&t->headerBox);
    _cr_gtk_add_class(t->headerBox, "cr-table-header");
    _cr_gtk_overlay_add(t->headerStrip, t->headerBox);
    /* hidden after it is added: GTK 3 shows a widget when it is added to a box */
    _cr_gtk_box_append(vbox, t->headerStrip);
    gtk_widget_set_visible(t->headerStrip, FALSE);
    gtk_widget_set_visible(t->headerBox, FALSE);

    t->headerSep = gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
    g_object_add_weak_pointer(G_OBJECT(t->headerSep), (gpointer *)&t->headerSep);
    _cr_gtk_box_append(vbox, t->headerSep);
    gtk_widget_set_visible(t->headerSep, FALSE);

    GtkWidget *list = gtk_list_box_new();
    t->listBox = list;
    _cr_gtk_add_class(list, "cr-table");
    if (outline) _cr_gtk_add_class(list, "cr-outline");
    gtk_widget_set_hexpand(list, TRUE);
    gtk_widget_set_vexpand(list, TRUE);
    gtk_list_box_set_selection_mode(GTK_LIST_BOX(list), GTK_SELECTION_SINGLE);
    gtk_list_box_set_activate_on_single_click(GTK_LIST_BOX(list), FALSE);
    g_signal_connect(list, "row-selected", G_CALLBACK(_cr_listbox_row_selected_cb), view);
    g_signal_connect(list, "row-activated", G_CALLBACK(_cr_listbox_row_activated_cb), view);
    /* The list is not owned: the window destroys it (and GTK finalises it) before the table is released, when the
       table is released after the window. The weak pointer clears the field then, so nothing touches a freed widget. */
    g_object_add_weak_pointer(G_OBJECT(list), (gpointer *)&t->listBox);
    _cr_gtk_box_append(vbox, list);
    /* A press and move on a row starts a drag of the rows when the data source can write them (it does nothing
       otherwise); the press itself is left to the list for the selection. */
    GtkGesture *dragGesture = _cr_gtk_add_drag(list, GDK_BUTTON_PRIMARY, GTK_PHASE_CAPTURE);
    g_signal_connect(dragGesture, "drag-begin", G_CALLBACK(_cr_table_drag_begin_cb), view);
    g_signal_connect(dragGesture, "drag-update", G_CALLBACK(_cr_table_drag_update_cb), view);
    /* The rows are plain widgets: without this the table never hears of a secondary click (no context menu).
       A field being edited keeps its own text menu. */
    _CRViewForwardSecondaryClicks((__bridge NSView *)view, list);
    _cr_gtk_watch_width(vbox, &_cr_table_width_func);
    return vbox;
}

void _crb_table_release(CRViewPeer peer, void *view) {
    _CRTablePeer *t = _cr_table_data(peer);
    if (!t) return;
    if (t->listBox) {
        _CRDisconnectWidgetTreeSignals(t->listBox, view);
        g_clear_weak_pointer(&t->listBox);
    }
    t->view = NULL;
}

BOOL _crb_table_has_list(CRViewPeer peer) {
    return _cr_table_list(peer) != NULL;
}

/* --- Columns and header --- */

/* The titles of the header lie where the cells of the rows do */
static void _cr_table_fill_header(_CRTablePeer *t) {
    if (!t->headerBox) return;
    gtk_box_set_spacing(GTK_BOX(t->headerBox), (int)t->geometry.spacing);
    NSUInteger first = NSNotFound, last = NSNotFound;
    for (NSUInteger i = 0; i < t->columnCount; i++) {
        if (t->columns[i].hidden) continue;
        if (first == (NSUInteger)NSNotFound) first = i;
        last = i;
    }
    NSUInteger i = 0;
    for (GtkWidget *w = _cr_gtk_first_child(t->headerBox); w && i < t->columnCount; w = _cr_gtk_next_sibling(w), i++) {
        CRTableColumnLayout col = t->columns[i];
        gtk_widget_set_size_request(w, col.width > 0.0 ? (int)col.width : -1, -1);
        gtk_widget_set_margin_start(w, i == first ? (int)col.x : 0);
        gtk_widget_set_visible(w, col.hidden ? FALSE : TRUE);
        /* a thin line after every title but the last shown one, as AppKit's header cells are separated */
        if (!col.hidden && i != last) _cr_gtk_add_class(w, "cr-th-sep");
        else _cr_gtk_remove_class(w, "cr-th-sep");
    }
}

/* The row view of a row of the list, NULL if it has none */
static GtkWidget *_cr_table_row_view(GtkListBoxRow *row) {
    GtkWidget *child = _cr_gtk_list_row_child(row);
    return child && GTK_IS_OVERLAY(child) ? _cr_gtk_overlay_main(child) : child;
}

void _crb_table_set_columns(CRViewPeer peer, const CRTableColumnLayout *columns, NSUInteger count,
                            CRTableGeometry geometry) {
    _CRTablePeer *t = _cr_table_data(peer);
    if (!t) return;
    g_free(t->columns);
    t->columns = count ? g_new(CRTableColumnLayout, count) : NULL;
    for (NSUInteger i = 0; i < count; i++) t->columns[i] = columns[i];
    t->columnCount = count;
    t->geometry = geometry;
}

void _crb_table_apply_columns(CRViewPeer peer) {
    _CRTablePeer *t = _cr_table_data(peer);
    if (!t || !t->listBox) return;
    _cr_table_fill_header(t);
    int width = (int)t->geometry.requestWidth;
    gtk_widget_set_margin_top(t->listBox, (int)t->geometry.top);
    gtk_widget_set_margin_bottom(t->listBox, (int)t->geometry.bottom);
    gtk_widget_set_size_request(t->listBox, width, -1);
    for (GtkWidget *row = _cr_gtk_first_child(t->listBox); row; row = _cr_gtk_next_sibling(row)) {
        GtkWidget *view = GTK_IS_LIST_BOX_ROW(row) ? _cr_table_row_view(GTK_LIST_BOX_ROW(row)) : NULL;
        if (!view) continue;
        int height = -1;
        gtk_widget_get_size_request(view, NULL, &height);
        gtk_widget_set_size_request(view, width, height);
    }
}

void _crb_table_set_header(CRViewPeer peer, NSArray<NSString *> *titles) {
    _CRTablePeer *t = _cr_table_data(peer);
    if (!t || !t->headerBox || !t->headerSep) return;
    GtkWidget *child;
    while ((child = _cr_gtk_first_child(t->headerBox)) != NULL) {
        _cr_gtk_box_remove(t->headerBox, child);
    }
    BOOL show = titles.count > 0;
    if (t->headerStrip) gtk_widget_set_visible(t->headerStrip, show ? TRUE : FALSE);
    gtk_widget_set_visible(t->headerBox, show ? TRUE : FALSE);
    gtk_widget_set_visible(t->headerSep, show ? TRUE : FALSE);

    for (NSUInteger c = 0; c < titles.count; c++) {
        GtkWidget *lbl = gtk_label_new([titles[c] UTF8String]);
        gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
        /* a long title is cut at the column's edge */
        gtk_label_set_ellipsize(GTK_LABEL(lbl), PANGO_ELLIPSIZE_END);
        gtk_label_set_max_width_chars(GTK_LABEL(lbl), 1);
        _cr_gtk_box_append(t->headerBox, lbl);
    }
    _cr_table_fill_header(t); /* after they are added: that shows them, and a hidden column stays hidden */
}

/* --- Rows --- */

/* The label of a cell shows the text, with the font (family, size, bold, italic) as Pango attributes. The foreground
   colour is left to the theme, so that a selected row keeps the selection's text colour. */
static void _cr_label_set_cell_value(GtkWidget *label, NSString *text, NSFont *font) {
    gtk_label_set_text(GTK_LABEL(label), [text UTF8String]);
    PangoAttrList *list = NULL;
    if (font) {
        list = pango_attr_list_new();
        NSString *fam = font.fontName;
        if (fam.length > 0 && ![fam isEqualToString:_CRSystemFontFamily()]) {
            pango_attr_list_insert(list, pango_attr_family_new([fam UTF8String]));
        }
        if (font.pointSize > 0.0) {
            /* AppKit points are pixels, as in the fonts of the controls */
            pango_attr_list_insert(list, pango_attr_size_new_absolute((int)(font.pointSize * PANGO_SCALE)));
        }
        pango_attr_list_insert(list, pango_attr_weight_new(font.isBold ? PANGO_WEIGHT_BOLD : PANGO_WEIGHT_NORMAL));
        NSString *name = [font.fontName lowercaseString];
        if ([name rangeOfString:@"italic"].location != NSNotFound || [name rangeOfString:@"oblique"].location != NSNotFound) {
            pango_attr_list_insert(list, pango_attr_style_new(PANGO_STYLE_ITALIC));
        }
    }
    gtk_label_set_attributes(GTK_LABEL(label), list);
    if (list) pango_attr_list_unref(list);
}

/* The list shows the row view, which places the cells itself; an expandable outline row has the arrow over it */
static void _cr_table_append_row(_CRTablePeer *t, CRTableRow *row, NSInteger rowIndex) {
    GtkWidget *view = (GtkWidget *)[row.view _peer];
    if (!view) return;
    gtk_widget_set_size_request(view, (int)t->geometry.requestWidth, (int)row.height);
    if (row.group) _cr_gtk_add_class(view, "cr-outline-group");
    GtkWidget *child = view;
    if (row.expandable && !row.group) {
        child = gtk_overlay_new();
        _cr_gtk_overlay_set_main(child, view);
        GtkWidget *arrow = _cr_gtk_icon_button_new(row.expanded ? "pan-down-symbolic" : "pan-end-symbolic");
        _cr_gtk_button_set_framed(arrow, FALSE);
        _cr_gtk_add_class(arrow, "cr-outline-arrow");
        gtk_widget_set_halign(arrow, GTK_ALIGN_START);
        gtk_widget_set_valign(arrow, GTK_ALIGN_CENTER);
        /* the button (14 wide) is centred on the arrow's place */
        gtk_widget_set_margin_start(arrow, MAX((int)row.indent + CR_TABLE_ARROW_WIDTH / 2 - 7, 0));
        _cr_gtk_set_focusable(arrow, FALSE);
        g_object_set_data(G_OBJECT(arrow), "cr-row", GINT_TO_POINTER((int)rowIndex + 1));
        g_signal_connect(arrow, "clicked", G_CALLBACK(_cr_outline_disclosure_cb), t->view);
        _cr_gtk_overlay_add(child, arrow);
    }
    _cr_gtk_list_append(t->listBox, child);
    if (row.group) {
        /* a section title is not a row one can select */
        GtkWidget *lbrow = gtk_widget_get_parent(child);
        if (lbrow && GTK_IS_LIST_BOX_ROW(lbrow)) {
            gtk_list_box_row_set_selectable(GTK_LIST_BOX_ROW(lbrow), FALSE);
            gtk_list_box_row_set_activatable(GTK_LIST_BOX_ROW(lbrow), FALSE);
        }
    }
}

void _crb_table_remove_rows(CRViewPeer peer) {
    GtkWidget *list = _cr_table_list(peer);
    if (!list) return;
    GtkWidget *child;
    while ((child = _cr_gtk_first_child(list)) != NULL) {
        _cr_gtk_list_remove(list, child);
    }
}

void _crb_table_add_rows(CRViewPeer peer, NSInteger count) {
    _CRTablePeer *t = _cr_table_data(peer);
    if (!t) return;
    for (NSInteger r = 0; r < count && t->view && t->listBox; r++) {
        CRTableRow *row = [_cr_table_view(t) _peerRow:r];
        if (!t->listBox) return;
        _cr_table_append_row(t, row, r);
    }
}

static GtkListBoxRow *_cr_table_row(CRViewPeer peer, NSInteger row) {
    GtkWidget *list = _cr_table_list(peer);
    return list && row >= 0 ? gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), (int)row) : NULL;
}

NSInteger _crb_table_row_count(CRViewPeer peer) {
    GtkWidget *list = _cr_table_list(peer);
    NSInteger n = 0;
    for (GtkWidget *w = list ? _cr_gtk_first_child(list) : NULL; w; w = _cr_gtk_next_sibling(w)) {
        if (GTK_IS_LIST_BOX_ROW(w)) n++;
    }
    return n;
}

void _crb_table_set_row_height(CRViewPeer peer, NSInteger row, CGFloat height) {
    _CRTablePeer *t = _cr_table_data(peer);
    GtkListBoxRow *r = _cr_table_row(peer, row);
    GtkWidget *view = r ? _cr_table_row_view(r) : NULL;
    if (view) gtk_widget_set_size_request(view, (int)t->geometry.requestWidth, (int)height);
}

/* --- The text of a cell of a table without views --- */

CRViewPeer _crb_table_text_create(void) {
    GtkWidget *label = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(label), 0.0f);
    /* a long text is cut at the column's edge */
    gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
    gtk_label_set_max_width_chars(GTK_LABEL(label), 1);
    return label;
}

void _crb_table_text_set(CRViewPeer peer, NSString *text, NSFont *font) {
    if (peer) _cr_label_set_cell_value((GtkWidget *)peer, text, font);
}

/* --- Look --- */

static void _cr_table_set_class(CRViewPeer peer, const char *name, BOOL on) {
    GtkWidget *list = _cr_table_list(peer);
    if (!list) return;
    if (on) _cr_gtk_add_class(list, name);
    else _cr_gtk_remove_class(list, name);
}

void _crb_table_set_striped(CRViewPeer peer, BOOL striped) {
    _cr_table_set_class(peer, "cr-striped", striped);
}

void _crb_table_set_source_list(CRViewPeer peer, BOOL sourceList) {
    _cr_table_set_class(peer, "cr-source-list", sourceList);
}

void _crb_table_set_emphasized(CRViewPeer peer, BOOL emphasized) {
    _cr_table_set_class(peer, "cr-emphasized", emphasized);
}

/* --- Selection --- */

void _crb_table_set_allows_multiple(CRViewPeer peer, BOOL multiple) {
    _CRTablePeer *t = _cr_table_data(peer);
    GtkWidget *list = t ? t->listBox : NULL;
    if (!list) return;
    gtk_list_box_set_selection_mode(GTK_LIST_BOX(list), multiple ? GTK_SELECTION_MULTIPLE : GTK_SELECTION_SINGLE);
    if (multiple && !g_object_get_data(G_OBJECT(list), "cr-select-gesture")) {
        g_object_set_data(G_OBJECT(list), "cr-select-gesture", GINT_TO_POINTER(1));
        /* the primary button only, which is what a new click gesture listens to */
        GtkGesture *click = _cr_gtk_add_click(list, GDK_BUTTON_PRIMARY, GTK_PHASE_CAPTURE);
        g_signal_connect(click, "pressed", G_CALLBACK(_cr_table_pressed_cb), t->view);
        g_signal_connect(click, "released", G_CALLBACK(_cr_table_released_cb), t->view);
    }
}

NSInteger _crb_table_selected_row(CRViewPeer peer) {
    GtkWidget *list = _cr_table_list(peer);
    if (!list) return -1;
    GtkListBoxRow *row = gtk_list_box_get_selected_row(GTK_LIST_BOX(list));
    return row ? (NSInteger)gtk_list_box_row_get_index(row) : -1;
}

NSIndexSet *_crb_table_selected_rows(CRViewPeer peer) {
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    GtkWidget *list = _cr_table_list(peer);
    if (!list) return set;
    GList *selected = gtk_list_box_get_selected_rows(GTK_LIST_BOX(list));
    for (GList *l = selected; l != NULL; l = l->next) {
        int idx = gtk_list_box_row_get_index(GTK_LIST_BOX_ROW(l->data));
        if (idx >= 0) [set addIndex:(NSUInteger)idx];
    }
    g_list_free(selected);
    return set;
}

void _crb_table_select_rows(CRViewPeer peer, NSIndexSet *rows, BOOL extend) {
    GtkWidget *list = _cr_table_list(peer);
    if (!list) return;
    GtkListBox *box = GTK_LIST_BOX(list);
    g_object_set_data(G_OBJECT(box), "cr-selection-quiet", GINT_TO_POINTER(1));
    if (!extend) gtk_list_box_unselect_all(box);
    for (NSUInteger i = rows.firstIndex; i != (NSUInteger)NSNotFound; i = [rows indexGreaterThanIndex:i]) {
        GtkListBoxRow *row = gtk_list_box_get_row_at_index(box, (int)i);
        if (row) gtk_list_box_select_row(box, row);
    }
    g_object_set_data(G_OBJECT(box), "cr-selection-quiet", NULL);
    g_signal_emit_by_name(box, "row-selected", gtk_list_box_get_selected_row(box));
}

void _crb_table_deselect_all(CRViewPeer peer) {
    GtkWidget *list = _cr_table_list(peer);
    if (list) gtk_list_box_unselect_all(GTK_LIST_BOX(list));
}

/* --- Places --- */

void _crb_table_scroll_row_to_visible(CRViewPeer peer, NSInteger row) {
    GtkListBoxRow *r = _cr_table_row(peer, row);
    GtkWidget *sw = r ? gtk_widget_get_ancestor(GTK_WIDGET(r), GTK_TYPE_SCROLLED_WINDOW) : NULL;
    if (!sw) return;
    GtkAdjustment *adj = gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(sw));
    GdkRectangle b;
    if (!adj || !_cr_gtk_bounds(GTK_WIDGET(r), (GtkWidget *)peer, &b)) return;
    double top = b.y, bottom = b.y + b.height;
    double value = gtk_adjustment_get_value(adj), page = gtk_adjustment_get_page_size(adj);
    /* the first and the last row take the table's margin with them, as AppKit does */
    _CRTablePeer *t = _cr_table_data(peer);
    if (t && row == 0) top -= t->geometry.top;
    if (t && row == _crb_table_row_count(peer) - 1) bottom += t->geometry.bottom;
    if (top < value) {
        gtk_adjustment_set_value(adj, top);
    } else if (bottom > value + page) {
        gtk_adjustment_set_value(adj, bottom - page);
    }
}

NSInteger _crb_table_row_for_view(CRViewPeer peer, CRViewPeer view) {
    GtkWidget *list = _cr_table_list(peer);
    if (!list) return -1;
    GtkWidget *row = gtk_widget_get_ancestor((GtkWidget *)view, GTK_TYPE_LIST_BOX_ROW);
    if (!row || gtk_widget_get_ancestor(row, GTK_TYPE_LIST_BOX) != list) return -1;
    return (NSInteger)gtk_list_box_row_get_index(GTK_LIST_BOX_ROW(row));
}

NSInteger _crb_table_row_at_list_y(CRViewPeer peer, double y) {
    GtkWidget *list = _cr_table_list(peer);
    GtkListBoxRow *row = list ? gtk_list_box_get_row_at_y(GTK_LIST_BOX(list), (int)y) : NULL;
    return row ? (NSInteger)gtk_list_box_row_get_index(row) : -1;
}

NSInteger _crb_table_row_at_point(CRViewPeer peer, double x, double y) {
    GtkWidget *list = _cr_table_list(peer);
    if (!list) return -1;
    double dstX, dstY;
    if (!_cr_gtk_translate_point((GtkWidget *)peer, list, x, y, &dstX, &dstY)) return -1;
    return _crb_table_row_at_list_y(peer, dstY);
}

BOOL _crb_table_locate_point(CRViewPeer peer, double x, double y, NSInteger *row, CGFloat *fraction, BOOL *above) {
    GtkWidget *list = _cr_table_list(peer);
    if (!list || !gtk_widget_get_mapped(list)) return NO;
    double dx, dy;
    if (!_cr_gtk_translate_point((GtkWidget *)peer, list, x, y, &dx, &dy)) return NO;
    GtkListBoxRow *r = gtk_list_box_get_row_at_y(GTK_LIST_BOX(list), (int)dy);
    *row = -1;
    *fraction = 0.5;
    *above = dy < 0;
    if (r) {
        GdkRectangle b;
        *row = (NSInteger)gtk_list_box_row_get_index(r);
        if (_cr_gtk_bounds(GTK_WIDGET(r), list, &b) && b.height > 0) *fraction = (dy - b.y) / b.height;
    }
    return YES;
}

BOOL _crb_table_row_frame(CRViewPeer peer, NSInteger row, NSRect *frame) {
    GtkListBoxRow *r = _cr_table_row(peer, row);
    GdkRectangle b;
    if (!r || !_cr_gtk_bounds(GTK_WIDGET(r), (GtkWidget *)peer, &b)) return NO;
    *frame = NSMakeRect(b.x, b.y, b.width, b.height);
    return YES;
}

/* the picture of the row is what the drag shows (GTK 3; GTK 4 draws no drag picture) */
NSImage *_crb_table_row_picture(CRViewPeer peer, NSInteger row, NSSize size) {
    GtkListBoxRow *r = _cr_table_row(peer, row);
    if (!r || size.width <= 0 || size.height <= 0 || !gtk_widget_get_mapped(GTK_WIDGET(r))) return nil;
    GtkWidget *rw = GTK_WIDGET(r);
    return [NSImage imageWithSize:size flipped:YES drawingHandler:^BOOL(NSRect dst) {
        (void)dst;
        /* a little see-through, so the feedback of the row under the pointer shows */
        cairo_t *cr = [NSGraphicsContext currentContext].CGContext;
        cairo_push_group(cr);
        BOOL drawn = _cr_gtk_widget_draw(rw, cr);
        cairo_pop_group_to_source(cr);
        cairo_paint_with_alpha(cr, 0.65);
        return drawn;
    }];
}

/* --- Drop feedback --- */

BOOL _crb_table_mark_drop(CRViewPeer peer, NSInteger row, CRTableDrop kind, BOOL show) {
    GtkWidget *list = _cr_table_list(peer);
    if (!list) return NO;
    GtkWidget *w = list;
    const char *name = "cr-drop-table";
    if (kind != CRTableDropWholeTable) {
        GtkListBoxRow *r = _cr_table_row(peer, row);
        if (!r) return NO;
        w = GTK_WIDGET(r);
        name = kind == CRTableDropOnRow ? "cr-drop-on" : kind == CRTableDropAboveRow ? "cr-drop-above" : "cr-drop-below";
    }
    if (show) _cr_gtk_add_class(w, name);
    else _cr_gtk_remove_class(w, name);
    return YES;
}
