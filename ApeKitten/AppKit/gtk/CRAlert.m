/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSAlert on GTK (backend/_crb_alert.h), the same for both versions: a modal GtkWindow with a nested GMainLoop, or the
 * same content in the window of a sheet.
 */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_alert.h"

typedef struct {
    GMainLoop *loop;
    NSModalResponse response;
    NSModalResponse escapeResponse; /* 0: Escape does nothing */
} _CRAlertModalState;

static void _cr_alert_sheet_clicked_cb(GtkButton *btn, gpointer user_data) {
    NSWindow *panel = (__bridge NSWindow *)user_data; /* keeps it alive until this returns */
    NSModalResponse resp = (NSModalResponse)(intptr_t)g_object_get_data(G_OBJECT(btn), "apekitten-response-id");
    [panel.sheetParent endSheet:panel returnCode:resp];
}

static gboolean _cr_alert_sheet_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType mods, gpointer user_data) {
    (void)keycode; (void)mods;
    if (keyval != GDK_KEY_Escape) return FALSE;
    NSWindow *panel = (__bridge NSWindow *)user_data;
    GtkWidget *dialog = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c));
    NSModalResponse resp = (NSModalResponse)(intptr_t)g_object_get_data(G_OBJECT(dialog), "apekitten-alert-escape");
    if (resp) [panel.sheetParent endSheet:panel returnCode:resp];
    return TRUE;
}

static void _cr_alert_button_clicked_cb(GtkButton *btn, gpointer user_data) {
    _CRAlertModalState *state = (_CRAlertModalState *)user_data;
    gpointer respPtr = g_object_get_data(G_OBJECT(btn), "apekitten-response-id");
    state->response = (NSModalResponse)(intptr_t)respPtr;
    if (state->loop && g_main_loop_is_running(state->loop)) {
        g_main_loop_quit(state->loop);
    }
}

/* Escape, or nothing when no button has it */
static void _cr_alert_escape(_CRAlertModalState *state) {
    if (!state->escapeResponse) return;
    state->response = state->escapeResponse;
    if (state->loop && g_main_loop_is_running(state->loop)) {
        g_main_loop_quit(state->loop);
    }
}

/* There is no close button, but the window manager may close the window all the same: that is Escape */
static gboolean _cr_alert_close_request_cb(GtkWindow *win, gpointer user_data) {
    (void)win;
    _cr_alert_escape((_CRAlertModalState *)user_data);
    /* Return TRUE so GTK does not destroy the window before runModal calls gtk_window_destroy(). */
    return TRUE;
}

static gboolean _cr_alert_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType mods, gpointer user_data) {
    (void)c; (void)keycode; (void)mods;
    if (keyval == GDK_KEY_Escape) {
        _cr_alert_escape((_CRAlertModalState *)user_data);
        return TRUE;
    }
    return FALSE;
}

/* A left aligned text of an alert, wrapped to the alert's width instead of widening it */
static GtkWidget *_cr_alert_label(const char *text) {
    GtkWidget *label = gtk_label_new(text);
    gtk_label_set_xalign(GTK_LABEL(label), 0.0f);
    _cr_gtk_label_set_wrap(label, TRUE, PANGO_WRAP_WORD_CHAR);
    gtk_label_set_max_width_chars(GTK_LABEL(label), 1);
    return label;
}

/* The icon, texts and buttons: the child of "box", or of the window when there is no box */
static void _cr_alert_build_content(_CRAlertSpec *spec, GtkWidget *dialog, GCallback clicked, gpointer data,
                                    GtkWidget *box) {
    const char *msg = spec.message ? [spec.message UTF8String] : "";
    const char *info = spec.informative ? [spec.informative UTF8String] : NULL;
    g_object_set_data_full(G_OBJECT(dialog), "apekitten-alert-primary", g_strdup(msg), g_free);
    g_object_set_data_full(G_OBJECT(dialog), "apekitten-alert-secondary", g_strdup(info ? info : ""), g_free);
    gtk_window_set_deletable(GTK_WINDOW(dialog), FALSE); /* no close button, as on macOS */

    /* As in macOS: a narrow column with the texts, the checkbox and buttons as wide as the alert */
    GtkWidget *vbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 16);
    gtk_widget_set_size_request(vbox, 260, -1);
    gtk_widget_set_margin_top(vbox, 16);
    gtk_widget_set_margin_bottom(vbox, 16);
    gtk_widget_set_margin_start(vbox, 16);
    gtk_widget_set_margin_end(vbox, 16);

    /* only a critical alert has an icon */
    if (spec.critical) {
        GtkWidget *icon = _cr_gtk_image_new_icon("dialog-warning", 48);
        gtk_widget_set_halign(icon, GTK_ALIGN_START);
        _cr_gtk_box_append(vbox, icon);
    }

    GtkWidget *textBox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
    GtkWidget *titleLabel = _cr_alert_label(msg);
    PangoAttrList *attrs = pango_attr_list_new();
    pango_attr_list_insert(attrs, pango_attr_weight_new(PANGO_WEIGHT_BOLD));
    gtk_label_set_attributes(GTK_LABEL(titleLabel), attrs);
    pango_attr_list_unref(attrs);
    _cr_gtk_box_append(textBox, titleLabel);
    if (info && info[0] != '\0') {
        _cr_gtk_box_append(textBox, _cr_alert_label(info));
    }
    _cr_gtk_box_append(vbox, textBox);

    if (spec.suppressionButton) {
        GtkWidget *check = [spec.suppressionButton _gtkWidget];
        if (check) {
            /* the alert keeps its checkbox, which may still be in the window it was shown in before */
            GtkWidget *previous = gtk_widget_get_parent(check);
            if (previous) _cr_gtk_box_remove(previous, check);
            GtkWidget *label = _cr_gtk_get_child(check);
            if (GTK_IS_LABEL(label)) gtk_label_set_max_width_chars(GTK_LABEL(label), 30);
            _cr_gtk_box_append(vbox, check);
        }
    }

    /* One button fills the width. Two share it, the first of the places is at the right. More are stacked. */
    NSUInteger count = spec.buttons.count;
    GtkWidget *btnBox = gtk_box_new(count > 2 ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_box_set_homogeneous(GTK_BOX(btnBox), TRUE);

    GtkWidget *defaultBtn = NULL, *firstBtn = NULL;
    for (NSNumber *place in spec.places) {
        NSUInteger i = place.unsignedIntegerValue;
        GtkWidget *btn = gtk_button_new_with_label([spec.buttons[i] UTF8String]);
        _cr_gtk_add_class(btn, "cr-alert-button");
        gtk_widget_set_hexpand(btn, TRUE);
        g_object_set_data(G_OBJECT(btn), "apekitten-response-id",
                          (gpointer)(intptr_t)(NSAlertFirstButtonReturn + (NSInteger)i));
        g_signal_connect(btn, "clicked", clicked, data);
        if (count == 2) _cr_gtk_box_prepend(btnBox, btn);
        else _cr_gtk_box_append(btnBox, btn);
        if (i == spec.defaultButton) defaultBtn = btn;
        if (i == 0) firstBtn = btn;
    }
    if (defaultBtn) _cr_gtk_add_class(defaultBtn, "suggested-action");

    _cr_gtk_box_append(vbox, btnBox);
    if (box) _cr_gtk_box_append(box, vbox);
    else _cr_gtk_set_child(dialog, vbox);

    /* Return presses the default button, so it has the focus, not the checkbox or another button. Without a default
       button the first one has it. */
    if (defaultBtn) _cr_gtk_window_set_default(dialog, defaultBtn);
    GtkWidget *focus = defaultBtn ? defaultBtn : firstBtn;
#if CR_GTK == 3
    /* GTK 3 builds the chain of focus children (where Tab goes on from) only with gtk_widget_grab_focus */
    gtk_widget_grab_focus(focus);
#else
    gtk_window_set_focus(GTK_WINDOW(dialog), focus);
#endif
}

NSModalResponse _crb_alert_run(_CRAlertSpec *spec, CRWindowPeer parent) {
    GtkWidget *dialog = _cr_gtk_window_new();
    gtk_window_set_modal(GTK_WINDOW(dialog), TRUE);
    gtk_window_set_resizable(GTK_WINDOW(dialog), FALSE);
    gtk_window_set_title(GTK_WINDOW(dialog), ""); /* an alert has no title */
    GtkWidget *parentGtk = _cr_panel_asking_dialog() ?: _cr_window_peer_widget(parent);
    if (parentGtk && gtk_widget_get_visible(parentGtk)) {
        gtk_window_set_transient_for(GTK_WINDOW(dialog), GTK_WINDOW(parentGtk));
        _cr_gtk_window_set_dialog(dialog, TRUE);
        /* over a sheet, the alert has to be in the sheet's group to block it */
        if (gtk_window_has_group(GTK_WINDOW(parentGtk))) {
            gtk_window_group_add_window(gtk_window_get_group(GTK_WINDOW(parentGtk)), GTK_WINDOW(dialog));
        }
    }

    _CRAlertModalState state = { g_main_loop_new(NULL, FALSE), NSAlertFirstButtonReturn,
                                 spec.escapeResponse };
    _cr_alert_build_content(spec, dialog, G_CALLBACK(_cr_alert_button_clicked_cb), &state, NULL);
    g_object_set_data(G_OBJECT(dialog), "apekitten-alert-state", &state);

    _cr_gtk_window_connect_close(dialog, _cr_alert_close_request_cb, &state);
    GtkEventController *keyCtrl = _cr_gtk_add_key(dialog, GTK_PHASE_BUBBLE);
    g_signal_connect(keyCtrl, "key-pressed", G_CALLBACK(_cr_alert_key_cb), &state);

    gtk_window_present(GTK_WINDOW(dialog));
    BOOL wasTerminating = _CRApplicationIsTerminating();
    _CRNestedLoopRun(state.loop);
    /* the loop was quit by termination, not by a button: no answer was given */
    if (!wasTerminating && _CRApplicationIsTerminating()) state.response = NSModalResponseAbort;
    g_main_loop_unref(state.loop);
    _cr_gtk_window_destroy(dialog);

    while (g_main_context_pending(NULL)) {
        g_main_context_iteration(NULL, FALSE);
    }

    return state.response;
}

BOOL _crb_alert_fill_window(CRWindowPeer window, _CRAlertSpec *spec, void *panel) {
    GtkWidget *dialog = _cr_window_peer_widget(window);
    g_object_set_data(G_OBJECT(dialog), "apekitten-alert-escape", (gpointer)(intptr_t)spec.escapeResponse);
    _cr_alert_build_content(spec, dialog, G_CALLBACK(_cr_alert_sheet_clicked_cb), panel, _cr_gtk_get_child(dialog));
    GtkEventController *keyCtrl = _cr_gtk_add_key(dialog, GTK_PHASE_BUBBLE);
    g_signal_connect(keyCtrl, "key-pressed", G_CALLBACK(_cr_alert_sheet_key_cb), panel);
    return YES;
}
