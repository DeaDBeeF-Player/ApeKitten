/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The GTK side of the panels (NSPanels.m, backend/_crb_panel.h): GtkFileDialog and GtkColorDialog on GTK 4,
   GtkFileChooserNative and GtkColorChooserDialog on GTK 3 */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_panel.h"

typedef struct {
    GMainLoop *loop;
    NSModalResponse response;
    GFile *singleFile;
    GListModel *multiFiles;
    BOOL isOpen;
    BOOL isFolder;
    BOOL isMulti;
    BOOL finished;          /* the answer of the dialog has come (GTK 4: also when it was cancelled by us) */
    GCancellable *cancellable; /* GTK 4: ends the dialog when the application terminates */
} _CRFileDialogState;

/* Runs the nested loop of a file dialog. When the application terminates the loop is quit but the dialog is still
   up: it is closed here, so that no answer arrives later for a state which is gone. The answer is "cancel". */
static void _cr_file_dialog_run(_CRFileDialogState *st, gpointer dialog) {
    BOOL wasTerminating = _CRApplicationIsTerminating();
    _CRNestedLoopRun(st->loop);
    if (!wasTerminating && _CRApplicationIsTerminating() && !st->finished) {
#if CR_GTK == 3
        gtk_native_dialog_hide(GTK_NATIVE_DIALOG(dialog));
#else
        (void)dialog;
        if (st->cancellable) g_cancellable_cancel(st->cancellable);
        gint64 end = g_get_monotonic_time() + 2 * G_USEC_PER_SEC;
        while (!st->finished && g_get_monotonic_time() < end) {
            g_main_context_iteration(NULL, FALSE);
            g_usleep(1000);
        }
#endif
        st->response = NSModalResponseCancel;
    }
}

#if CR_GTK == 3
/* CR-GTK3-STUB (6.7): the dialogs are GtkFileChooserNative (the desktop's own dialog through the portal when there
   is one, GTK's under X without it). The answer is the same as the GTK 4 one: a single file, or for several files a
   GListModel of GFile, so the code after the nested loop does not differ. */
static void _cr_file_chooser_response_cb(GtkNativeDialog *dialog, gint response, gpointer user_data) {
    _CRFileDialogState *st = (_CRFileDialogState *)user_data;
    if (response == GTK_RESPONSE_ACCEPT) {
        if (st->isOpen && st->isMulti && !st->isFolder) {
            GListStore *store = g_list_store_new(G_TYPE_FILE);
            GSList *files = gtk_file_chooser_get_files(GTK_FILE_CHOOSER(dialog));
            for (GSList *l = files; l; l = l->next) g_list_store_append(store, l->data);
            g_slist_free_full(files, g_object_unref);
            st->multiFiles = G_LIST_MODEL(store);
        } else {
            st->singleFile = gtk_file_chooser_get_file(GTK_FILE_CHOOSER(dialog));
        }
    }
    st->response = (st->singleFile || st->multiFiles) ? NSModalResponseOK : NSModalResponseCancel;
    st->finished = YES;
    gtk_native_dialog_hide(dialog);
    if (st->loop && g_main_loop_is_running(st->loop)) {
        g_main_loop_quit(st->loop);
    }
}
#else
static void _cr_file_dialog_done_cb(GObject *source, GAsyncResult *res, gpointer user_data) {
    _CRFileDialogState *st = (_CRFileDialogState *)user_data;
    GtkFileDialog *dlg = GTK_FILE_DIALOG(source);
    GError *err = NULL;
    st->finished = YES;
    if (st->isOpen) {
        if (st->isFolder) {
            st->singleFile = gtk_file_dialog_select_folder_finish(dlg, res, &err);
        } else if (st->isMulti) {
            st->multiFiles = gtk_file_dialog_open_multiple_finish(dlg, res, &err);
        } else {
            st->singleFile = gtk_file_dialog_open_finish(dlg, res, &err);
        }
    } else {
        st->singleFile = gtk_file_dialog_save_finish(dlg, res, &err);
    }
    if (err) {
        g_error_free(err);
        st->response = NSModalResponseCancel;
    } else if (st->singleFile || st->multiFiles) {
        st->response = NSModalResponseOK;
    } else {
        st->response = NSModalResponseCancel;
    }
    if (st->loop && g_main_loop_is_running(st->loop)) {
        g_main_loop_quit(st->loop);
    }
}
#endif

static GtkWindow *_cr_file_dialog_parent(NSWindow *win) {
    if (win) {
        GtkWidget *cw = [win.contentView _peer];
        GtkWidget *r = cw ? _cr_gtk_toplevel(cw) : NULL;
        if (r && GTK_IS_WINDOW(r)) return GTK_WINDOW(r);
    }
    GtkWindow *found = NULL;
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l && !found; l = l->next) {
        GtkWindow *w = GTK_WINDOW(l->data);
        if (gtk_window_is_active(w)) found = w;
    }
    _cr_gtk_toplevels_free(tops); /* the windows stay alive, the application holds them */
    return found;
}

/* Adds the path of the file, if it has one, and lets the file go */
static void _cr_file_dialog_take(GFile *file, NSMutableArray<NSString *> *paths) {
    gchar *p = g_file_get_path(file);
    if (p) {
        NSString *path = [NSString stringWithUTF8String:p];
        if (path) [paths addObject:path];
        g_free(p);
    }
    g_object_unref(file);
}

NSInteger _crb_panel_run_file_dialog(NSWindow *parentWindow, BOOL save, BOOL directories, BOOL multiple,
                                     NSString *title, NSString *name, NSArray<NSString *> **outPaths) {
    GtkWindow *parent = _cr_file_dialog_parent(parentWindow);
    _CRFileDialogState st = {
        g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL,
        !save, directories, multiple, NO, NULL
    };
#if CR_GTK == 4
    GtkFileDialog *dlg = gtk_file_dialog_new();
    gtk_file_dialog_set_modal(dlg, TRUE);
    if (title) gtk_file_dialog_set_title(dlg, [title UTF8String]);
    if (save && name) gtk_file_dialog_set_initial_name(dlg, [name UTF8String]);
    st.cancellable = g_cancellable_new();
    if (save) {
        gtk_file_dialog_save(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else if (st.isFolder) {
        gtk_file_dialog_select_folder(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else if (st.isMulti) {
        gtk_file_dialog_open_multiple(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else {
        gtk_file_dialog_open(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    }
#else
    GtkFileChooserAction action = save ? GTK_FILE_CHOOSER_ACTION_SAVE
                                  : st.isFolder ? GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER : GTK_FILE_CHOOSER_ACTION_OPEN;
    GtkFileChooserNative *dlg = gtk_file_chooser_native_new(title ? [title UTF8String] : NULL, parent, action,
                                                            save ? "_Save" : "_Open", "_Cancel");
    gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dlg), TRUE);
    if (save && name) gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(dlg), [name UTF8String]);
    if (st.isMulti && !st.isFolder) gtk_file_chooser_set_select_multiple(GTK_FILE_CHOOSER(dlg), TRUE);
    g_signal_connect(dlg, "response", G_CALLBACK(_cr_file_chooser_response_cb), &st);
    gtk_native_dialog_show(GTK_NATIVE_DIALOG(dlg));
#endif
    _cr_file_dialog_run(&st, dlg);
    g_main_loop_unref(st.loop);
    g_clear_object(&st.cancellable);
    g_object_unref(dlg);

    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    if (st.singleFile) {
        _cr_file_dialog_take(st.singleFile, paths);
    } else if (st.multiFiles) {
        guint n = g_list_model_get_n_items(st.multiFiles);
        for (guint i = 0; i < n; i++) {
            _cr_file_dialog_take(G_FILE(g_list_model_get_item(st.multiFiles, i)), paths);
        }
        g_object_unref(st.multiFiles);
    }
    *outPaths = paths;
    return st.response;
}

/* --- The colour dialog --- */

typedef void (^_CRColorChosen)(double red, double green, double blue, double alpha);

#if CR_GTK == 3
/* CR-GTK3-STUB (6.7): a GtkColorChooserDialog, shown at once; the answer comes with "response" */
static void _cr_color_dialog_response_cb(GtkDialog *dialog, gint response, gpointer user_data) {
    _CRColorChosen chosen = (__bridge _CRColorChosen)user_data;
    if (response == GTK_RESPONSE_OK) {
        GdkRGBA rgba;
        gtk_color_chooser_get_rgba(GTK_COLOR_CHOOSER(dialog), &rgba);
        chosen(rgba.red, rgba.green, rgba.blue, rgba.alpha);
    }
    gtk_widget_destroy(GTK_WIDGET(dialog));
}

/* Lets go of the block of a dialog which is gone */
static void _cr_color_dialog_release(gpointer user_data, GClosure *closure) {
    (void)closure;
    _CRColorChosen chosen = (__bridge_transfer _CRColorChosen)user_data;
    (void)chosen;
}
#else
static void _cr_color_dialog_chosen_cb(GObject *src, GAsyncResult *res, gpointer user_data) {
    _CRColorChosen chosen = (__bridge_transfer _CRColorChosen)user_data;
    GdkRGBA *rgba = gtk_color_dialog_choose_rgba_finish(GTK_COLOR_DIALOG(src), res, NULL);
    if (rgba) {
        chosen(rgba->red, rgba->green, rgba->blue, rgba->alpha);
        gdk_rgba_free(rgba);
    }
}
#endif

void _crb_panel_show_color_dialog(double red, double green, double blue, double alpha, BOOL showsAlpha,
                                  void (^chosen)(double red, double green, double blue, double alpha)) {
    GdkRGBA initial = { (float)red, (float)green, (float)blue, (float)alpha };
#if CR_GTK == 4
    GtkColorDialog *dlg = gtk_color_dialog_new();
    gtk_color_dialog_set_with_alpha(dlg, showsAlpha ? TRUE : FALSE);
    gtk_color_dialog_choose_rgba(dlg, NULL, &initial, NULL, _cr_color_dialog_chosen_cb,
                                 (__bridge_retained void *)[chosen copy]);
    g_object_unref(dlg);
#else
    GtkWidget *dlg = gtk_color_chooser_dialog_new(NULL, NULL);
    gtk_color_chooser_set_use_alpha(GTK_COLOR_CHOOSER(dlg), showsAlpha ? TRUE : FALSE);
    gtk_color_chooser_set_rgba(GTK_COLOR_CHOOSER(dlg), &initial);
    g_signal_connect_data(dlg, "response", G_CALLBACK(_cr_color_dialog_response_cb),
                          (__bridge_retained void *)[chosen copy], _cr_color_dialog_release, (GConnectFlags)0);
    gtk_window_present(GTK_WINDOW(dlg));
#endif
}
