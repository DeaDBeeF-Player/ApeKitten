/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The GTK side of the layout, the same for both versions: what the shared code asks of widgets
   (backend/_crb_layout.h), and the measure and allocate entry points of the view widget (_cr_backend.h). */

#import "_cr_internal_gtk.h"

BOOL _crb_view_hosts_subviews(CRViewPeer peer) {
    return _cr_view_widget_is_view((GtkWidget *)peer) ? YES : NO;
}

BOOL _crb_view_has_custom_layout(CRViewPeer peer) {
    return _crb_view_hosts_subviews(peer) && ((_CRAutoLayoutGtkWidget *)peer)->has_custom_layout;
}

CRViewPeer _crb_view_parent(CRViewPeer peer) {
    return gtk_widget_get_parent((GtkWidget *)peer);
}

BOOL _crb_view_is_scrolled_content(CRViewPeer peer) {
    GtkWidget *parent = gtk_widget_get_parent((GtkWidget *)peer);
    return parent && GTK_IS_VIEWPORT(parent);
}

void _crb_view_measure(CRViewPeer peer, BOOL vertical, int forSize, int *minimum, int *natural) {
    _cr_gtk_measure((GtkWidget *)peer, vertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL, forSize,
                    minimum, natural);
}

void _crb_view_measure_baseline(CRViewPeer peer, int *natural, int *baseline) {
    GtkWidget *gw = (GtkWidget *)peer;
    int minH = 0, natH = 0, minBase = -1, natBase = -1;
    if (gtk_widget_get_visible(gw)) {
        _cr_gtk_measure_baseline(gw, GTK_ORIENTATION_VERTICAL, -1, &minH, &natH, &minBase, &natBase);
    }
    if (natBase < 0 && natH > 0 && _cr_popup_list_is_widget(gw)) {
        /* the popup button reports no baseline; its text is one line, centred */
        natBase = _cr_popup_list_baseline(gw, natH);
    }
    *natural = natH;
    *baseline = natBase;
}

void _crb_view_preferred_size(CRViewPeer peer, int *minWidth, int *minHeight, int *natWidth, int *natHeight) {
    GtkRequisition minReq, natReq;
    gtk_widget_get_preferred_size((GtkWidget *)peer, &minReq, &natReq);
    *minWidth = minReq.width;
    *minHeight = minReq.height;
    *natWidth = natReq.width;
    *natHeight = natReq.height;
}

BOOL _crb_view_height_depends_on_width(CRViewPeer peer) {
    return gtk_widget_get_request_mode((GtkWidget *)peer) == GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH;
}

void _crb_view_set_size_request(CRViewPeer peer, int width, int height) {
    gtk_widget_set_size_request((GtkWidget *)peer, width, height);
}

void _crb_view_place(CRViewPeer peer, int x, int y, int width, int height) {
#if CR_GTK == 4
    /* GtkText centres its line with the ascent and the descent of the font, which it reads only when it is measured:
       in a field with a frame (the cell of a table) which nothing has measured the text would be at the top. (GTK
       keeps the result until the field changes.) */
    if (GTK_IS_EDITABLE(peer)) _cr_gtk_measure((GtkWidget *)peer, GTK_ORIENTATION_VERTICAL, -1, NULL, NULL);
#endif
    _cr_gtk_allocate_child((GtkWidget *)peer, x, y, width, height);
}

void _crb_view_queue_layout(CRViewPeer peer) {
    gtk_widget_queue_resize((GtkWidget *)peer);
}

/* --- The view widget's entry points --- */

GtkSizeRequestMode _cr_al_get_request_mode_impl(GtkWidget *widget) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (self->objc_container && _CRViewLayoutDependsOnWidth((__bridge NSView *)self->objc_container, widget)) {
        return GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH;
    }
    return GTK_SIZE_REQUEST_CONSTANT_SIZE;
}

void _cr_al_measure_impl(GtkWidget *widget, GtkOrientation orientation, int for_size, int *minimum, int *natural) {
    *minimum = 0;
    *natural = 0;
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (!self->objc_container) return;
    _CRViewLayoutMeasure((__bridge NSView *)self->objc_container, widget, orientation == GTK_ORIENTATION_VERTICAL,
                         for_size, minimum, natural);
}

void _cr_al_allocate_impl(GtkWidget *widget, int width, int height) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (self->objc_container && width > 0 && height > 0) {
        NSView *view = (__bridge NSView *)self->objc_container;
        _CRViewLayoutAllocate(view, widget, width, height);
    }
}
