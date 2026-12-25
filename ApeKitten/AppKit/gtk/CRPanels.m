/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The GTK side of the panels (NSPanels.m, backend/_crb_panel.h): GtkFileDialog on GTK 4,
   GtkFileChooserNative on GTK 3 */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_panel.h"
#import "../../Foundation/_CRLocalization.h"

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
    __unsafe_unretained _CRFileDialogRequest *request;
    GFile *agreedFile;      /* GTK 3: the file which GTK's own save dialog may end with (request.mayEndWithPath) */
} _CRFileDialogState;

static GtkWidget *g_askingDialog;

GtkWidget *_cr_panel_asking_dialog(void) {
    return g_askingDialog;
}

/* From the content types of the desktop (shared-mime-info) */
BOOL _crb_panel_knows_extension(NSString *extension) {
    gboolean uncertain = FALSE;
    char *type = g_content_type_guess([@"name." stringByAppendingString:extension].UTF8String, NULL, 0, &uncertain);
    BOOL known = type && !g_content_type_is_unknown(type);
    g_free(type);
    return known;
}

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
/* GTK 3: the dialogs are GtkFileChooserNative (the desktop's own dialog through the portal when there
   is one, GTK's under X without it). The answer is the same as the GTK 4 one: a single file, or for several files a
   GListModel of GFile, so the code after the nested loop does not differ. */
static void _cr_file_chooser_response_cb(GtkNativeDialog *dialog, gint response, gpointer user_data) {
    _CRFileDialogState *st = (_CRFileDialogState *)user_data;
    if (response == GTK_RESPONSE_ACCEPT) {
        if (st->isOpen && st->isMulti) { /* files or folders */
            GListStore *store = g_list_store_new(G_TYPE_FILE);
            GSList *files = gtk_file_chooser_get_files(GTK_FILE_CHOOSER(dialog));
            for (GSList *l = files; l; l = l->next) g_list_store_append(store, l->data);
            g_slist_free_full(files, g_object_unref);
            st->multiFiles = G_LIST_MODEL(store);
        } else if (st->agreedFile) {
            st->singleFile = g_object_ref(st->agreedFile);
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

/* The native chooser makes a GtkFileChooserDialog of its own in any case, which it shows when there is no portal, but
   has no function for it: it is the one which was not there before. NULL if there is none. */
static GtkWidget *_cr_file_chooser_own_dialog(GList *before) {
    GtkWidget *found = NULL;
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l && !found; l = l->next) {
        if (GTK_IS_FILE_CHOOSER_DIALOG(l->data) && !g_list_find(before, l->data)) found = l->data;
    }
    _cr_gtk_toplevels_free(tops); /* the native chooser holds it */
    return found;
}

/* GTK's own save dialog is about to end. This comes after GTK's handler (which holds back what is no file name) and
   before the one of the native chooser, which closes the dialog: it stays open when the file is not to be replaced. */
static void _cr_file_chooser_may_end_cb(GtkDialog *dialog, gint response, gpointer user_data) {
    _CRFileDialogState *st = (_CRFileDialogState *)user_data;
    if (response != GTK_RESPONSE_ACCEPT) return;
    BOOL may = NO;
    if (!g_askingDialog) { /* (a click which waited behind the question asks nothing again) */
        GFile *file = gtk_file_chooser_get_file(GTK_FILE_CHOOSER(dialog));
        gchar *p = file ? g_file_get_path(file) : NULL;
        NSString *path = p ? [NSString stringWithUTF8String:p] : nil;
        g_free(p);
        g_askingDialog = GTK_WIDGET(dialog);
        may = !path || st->request.mayEndWithPath(path);
        g_askingDialog = NULL;
        /* the answer is for this file, whatever is selected in the dialog by now */
        if (may) g_set_object(&st->agreedFile, file);
        g_clear_object(&file);
    }
    if (!may) g_signal_stop_emission_by_name(dialog, "response");
}

/* Has the panel ask before a file is replaced, in place of GTK, which knows only the name as it was typed. A dialog of
   the portal is not changed by this: it always asks about that name itself. */
static void _cr_file_chooser_ask_in_dialog(GtkFileChooserNative *dlg, _CRFileDialogState *st) {
    GtkWidget *own = g_object_get_data(G_OBJECT(dlg), "apekitten-own-dialog");
    if (!own || !st->request.mayEndWithPath) return;
    gtk_file_chooser_set_do_overwrite_confirmation(GTK_FILE_CHOOSER(dlg), FALSE);
    g_signal_connect(own, "response", G_CALLBACK(_cr_file_chooser_may_end_cb), st);
}
#else
static void _cr_file_dialog_done_cb(GObject *source, GAsyncResult *res, gpointer user_data) {
    _CRFileDialogState *st = (_CRFileDialogState *)user_data;
    GtkFileDialog *dlg = GTK_FILE_DIALOG(source);
    GError *err = NULL;
    st->finished = YES;
    if (st->isOpen) {
        if (st->isFolder && st->isMulti) {
            st->multiFiles = gtk_file_dialog_select_multiple_folders_finish(dlg, res, &err);
        } else if (st->isFolder) {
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

/* The label of the accept button for a prompt: GTK takes "_" for a mnemonic, so it is doubled */
static NSString *_cr_file_dialog_accept_label(_CRFileDialogRequest *r) {
    if (!r.prompt.length) return r.save ? _CRLocalized(@"_Save") : _CRLocalized(@"_Open");
    return [r.prompt stringByReplacingOccurrencesOfString:@"_" withString:@"__"];
}

/* The folder the dialog starts in: the one asked for if it is there, else the home folder. The caller releases. */
static GFile *_cr_file_dialog_start_folder(_CRFileDialogRequest *r) {
    if (r.directory.length) {
        GFile *f = g_file_new_for_path([r.directory UTF8String]);
        if (g_file_query_file_type(f, G_FILE_QUERY_INFO_NONE, NULL) == G_FILE_TYPE_DIRECTORY) return f;
        g_object_unref(f);
    }
    return g_file_new_for_path(g_get_home_dir());
}

/* The filter of the extensions, "*.[mM][pP]3" for each: the patterns of GTK are case sensitive. The caller owns it. */
static GtkFileFilter *_cr_file_dialog_filter(NSArray<NSString *> *extensions) {
    GtkFileFilter *filter = gtk_file_filter_new();
    gtk_file_filter_set_name(filter, [_CRLocalized(@"Supported files") UTF8String]);
    for (NSString *ext in extensions) {
        NSMutableString *glob = [NSMutableString stringWithString:@"*."];
        for (NSUInteger i = 0; i < ext.length; i++) {
            NSString *c = [ext substringWithRange:NSMakeRange(i, 1)];
            NSString *up = [c uppercaseString];
            if ([@"[]*?\\" rangeOfString:c].location != NSNotFound) {
                [glob appendFormat:@"\\%@", c];
            } else if ([up isEqualToString:c]) {
                [glob appendString:c];
            } else {
                [glob appendFormat:@"[%@%@]", c, up];
            }
        }
        gtk_file_filter_add_pattern(filter, [glob UTF8String]);
    }
    return filter;
}

#if CR_GTK == 4
/* The dialog of a request (GTK 4: GtkFileDialog has no message line and always lets a folder be made) */
static GtkFileDialog *_cr_file_dialog_new(_CRFileDialogRequest *r) {
    GtkFileDialog *dlg = gtk_file_dialog_new();
    gtk_file_dialog_set_modal(dlg, TRUE);
    gtk_file_dialog_set_title(dlg, [r.title UTF8String]);
    NSString *accept = _cr_file_dialog_accept_label(r);
    gtk_file_dialog_set_accept_label(dlg, [accept UTF8String]);
    if (r.save && r.name) gtk_file_dialog_set_initial_name(dlg, [r.name UTF8String]);
    GFile *folder = _cr_file_dialog_start_folder(r);
    gtk_file_dialog_set_initial_folder(dlg, folder);
    g_object_unref(folder);
    if (!r.directories && r.extensions.count) {
        GtkFileFilter *filter = _cr_file_dialog_filter(r.extensions);
        GListStore *store = g_list_store_new(GTK_TYPE_FILE_FILTER);
        g_list_store_append(store, filter);
        gtk_file_dialog_set_filters(dlg, G_LIST_MODEL(store));
        gtk_file_dialog_set_default_filter(dlg, filter);
        g_object_unref(store);
        g_object_unref(filter);
    }
    return dlg;
}
#else
/* The dialog of a request (GTK 3: the message is a label above the list, which only GTK's own dialog shows, not a
   portal's) */
static GtkFileChooserNative *_cr_file_dialog_new(_CRFileDialogRequest *r, GtkWindow *parent) {
    GtkFileChooserAction action = r.save ? GTK_FILE_CHOOSER_ACTION_SAVE
                                  : r.directories ? GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER : GTK_FILE_CHOOSER_ACTION_OPEN;
    NSString *accept = _cr_file_dialog_accept_label(r);
    GList *before = _cr_gtk_toplevels();
    GtkFileChooserNative *dlg = gtk_file_chooser_native_new([r.title UTF8String], parent, action,
                                                            [accept UTF8String],
                                                            [_CRLocalized(@"_Cancel") UTF8String]);
    g_object_set_data(G_OBJECT(dlg), "apekitten-own-dialog", _cr_file_chooser_own_dialog(before));
    _cr_gtk_toplevels_free(before);
    GtkFileChooser *chooser = GTK_FILE_CHOOSER(dlg);
    gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dlg), TRUE);
    if (r.save && r.name) gtk_file_chooser_set_current_name(chooser, [r.name UTF8String]);
    /* works for the folder action too: several folders can be picked, and get_files returns all of them */
    if (r.multiple && !r.save) gtk_file_chooser_set_select_multiple(chooser, TRUE);
    gtk_file_chooser_set_create_folders(chooser, r.canCreateDirectories ? TRUE : FALSE);
    GFile *folder = _cr_file_dialog_start_folder(r);
    gtk_file_chooser_set_current_folder_file(chooser, folder, NULL);
    g_object_unref(folder);
    /* Off by default in GTK 3. The panel asks instead where it can (_cr_file_chooser_ask_in_dialog). */
    if (r.save) gtk_file_chooser_set_do_overwrite_confirmation(chooser, TRUE);
    if (!r.directories && r.extensions.count) {
        GtkFileFilter *filter = _cr_file_dialog_filter(r.extensions);
        gtk_file_chooser_add_filter(chooser, filter); /* takes the floating reference */
    }
    if (r.message.length) {
        GtkWidget *label = gtk_label_new([r.message UTF8String]);
        gtk_label_set_xalign(GTK_LABEL(label), 0);
        gtk_widget_show(label);
        gtk_file_chooser_set_extra_widget(chooser, label);
    }
    return dlg;
}
#endif

/* What the dialog of the panel has been given, for the tests (the dialog is made and let go, not shown): "title",
   "accept" (the label, mnemonic as GTK has it), "folder" (a path), "name", "patterns" (the filter's, an array), and
   on GTK 3 "message" (the label above the list), "createFolders" and "asksToReplace" */
NSDictionary *_cr_file_dialog_describe(NSSavePanel *panel) {
    _CRFileDialogRequest *r = [panel _cr_fileDialogRequest];
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    GtkFileFilter *filter = NULL;
#if CR_GTK == 4
    GtkFileDialog *dlg = _cr_file_dialog_new(r);
    d[@"title"] = @(gtk_file_dialog_get_title(dlg));
    if (gtk_file_dialog_get_accept_label(dlg)) d[@"accept"] = @(gtk_file_dialog_get_accept_label(dlg));
    GFile *folder = gtk_file_dialog_get_initial_folder(dlg);
    char *path = folder ? g_file_get_path(folder) : NULL;
    if (path) d[@"folder"] = @(path);
    g_free(path);
    if (gtk_file_dialog_get_initial_name(dlg)) d[@"name"] = @(gtk_file_dialog_get_initial_name(dlg));
    GListModel *filters = gtk_file_dialog_get_filters(dlg);
    if (filters && g_list_model_get_n_items(filters) > 0) filter = g_list_model_get_item(filters, 0);
#else
    GtkFileChooserNative *dlg = _cr_file_dialog_new(r, NULL);
    GtkFileChooser *chooser = GTK_FILE_CHOOSER(dlg);
    d[@"title"] = @(gtk_native_dialog_get_title(GTK_NATIVE_DIALOG(dlg)) ?: "");
    d[@"accept"] = @(gtk_file_chooser_native_get_accept_label(dlg) ?: "");
    /* GTK 3 tells the current folder only once the dialog has been shown: show it for a moment and hide it again */
    GFile *folder = gtk_file_chooser_get_current_folder_file(chooser);
    if (!folder) {
        gtk_native_dialog_show(GTK_NATIVE_DIALOG(dlg));
        gint64 end = g_get_monotonic_time() + 3 * G_USEC_PER_SEC;
        while (!folder && g_get_monotonic_time() < end) {
            while (g_main_context_iteration(NULL, FALSE)) {}
            folder = gtk_file_chooser_get_current_folder_file(chooser);
            if (!folder) g_usleep(5000);
        }
        gtk_native_dialog_hide(GTK_NATIVE_DIALOG(dlg));
    }
    char *path = folder ? g_file_get_path(folder) : NULL;
    if (path) d[@"folder"] = @(path);
    g_free(path);
    if (folder) g_object_unref(folder);
    char *name = r.save ? gtk_file_chooser_get_current_name(chooser) : NULL;
    if (name) d[@"name"] = @(name);
    g_free(name);
    GSList *filters = gtk_file_chooser_list_filters(chooser);
    if (filters) filter = g_object_ref(filters->data);
    g_slist_free(filters);
    GtkWidget *extra = gtk_file_chooser_get_extra_widget(chooser);
    if (extra && GTK_IS_LABEL(extra)) d[@"message"] = @(gtk_label_get_text(GTK_LABEL(extra)));
    d[@"createFolders"] = @(gtk_file_chooser_get_create_folders(chooser) ? YES : NO);
    d[@"asksToReplace"] = @(gtk_file_chooser_get_do_overwrite_confirmation(chooser) ? YES : NO);
    d[@"multiple"] = @(gtk_file_chooser_get_select_multiple(chooser) ? YES : NO);
    d[@"folders"] = @(gtk_file_chooser_get_action(chooser) == GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER ? YES : NO);
#endif
    NSMutableArray *patterns = [NSMutableArray array];
    if (filter) {
        GVariant *v = gtk_file_filter_to_gvariant(filter);
        GVariantIter *it = NULL;
        const char *fname = NULL;
        g_variant_get(v, "(&sa(us))", &fname, &it);
        guint type;
        const char *pat;
        while (g_variant_iter_next(it, "(u&s)", &type, &pat)) [patterns addObject:@(pat)];
        g_variant_iter_free(it);
        g_variant_unref(v);
        g_object_unref(filter);
    }
    d[@"patterns"] = patterns;
    g_object_unref(dlg);
    return d;
}

NSInteger _crb_panel_run_file_dialog(NSWindow *parentWindow, _CRFileDialogRequest *request,
                                     NSArray<NSString *> **outPaths) {
    GtkWindow *parent = _cr_file_dialog_parent(parentWindow);
    BOOL save = request.save;
    _CRFileDialogState st = {
        g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL,
        !save, request.directories, request.multiple, NO, NULL, request, NULL
    };
#if CR_GTK == 4
    GtkFileDialog *dlg = _cr_file_dialog_new(request);
    st.cancellable = g_cancellable_new();
    if (save) {
        gtk_file_dialog_save(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else if (st.isFolder && st.isMulti) {
        gtk_file_dialog_select_multiple_folders(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else if (st.isFolder) {
        gtk_file_dialog_select_folder(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else if (st.isMulti) {
        gtk_file_dialog_open_multiple(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else {
        gtk_file_dialog_open(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    }
#else
    GtkFileChooserNative *dlg = _cr_file_dialog_new(request, parent);
    if (save) _cr_file_chooser_ask_in_dialog(dlg, &st); /* before it is shown: its handler has to come first */
    g_signal_connect(dlg, "response", G_CALLBACK(_cr_file_chooser_response_cb), &st);
    gtk_native_dialog_show(GTK_NATIVE_DIALOG(dlg));
#endif
    _cr_file_dialog_run(&st, dlg);
    g_main_loop_unref(st.loop);
    g_clear_object(&st.cancellable);
    g_clear_object(&st.agreedFile);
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
