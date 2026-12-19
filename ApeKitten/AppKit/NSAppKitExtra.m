/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#import <objc/runtime.h>
#import <stdlib.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- NSPanel, NSSavePanel, NSOpenPanel (GTK4 GtkFileDialog), NSWorkspace --- */

@implementation NSPanel
@end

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

@implementation NSSavePanel {
@protected
    NSURL *_url;
}

+ (NSSavePanel *)savePanel {
    return [[NSSavePanel alloc] init];
}

- (NSURL *)URL { return _url; }

static BOOL g_fileDialogOpen = NO;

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

- (NSModalResponse)_runModalForWindow:(NSWindow *)parentWindow {
    if (g_fileDialogOpen) return NSModalResponseCancel;
    g_fileDialogOpen = YES;
    [NSApplication sharedApplication];
#if CR_GTK == 4
    GtkFileDialog *dlg = gtk_file_dialog_new();
    gtk_file_dialog_set_modal(dlg, TRUE);
    if (self.title) gtk_file_dialog_set_title(dlg, [self.title UTF8String]);
    if (self.nameFieldStringValue) gtk_file_dialog_set_initial_name(dlg, [self.nameFieldStringValue UTF8String]);

    _CRFileDialogState st = { g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL, NO, NO, NO, NO, NULL };
    st.cancellable = g_cancellable_new();
    gtk_file_dialog_save(dlg, _cr_file_dialog_parent(parentWindow), st.cancellable, _cr_file_dialog_done_cb, &st);
#else
    GtkFileChooserNative *dlg = gtk_file_chooser_native_new(self.title ? [self.title UTF8String] : NULL,
                                                            _cr_file_dialog_parent(parentWindow),
                                                            GTK_FILE_CHOOSER_ACTION_SAVE, "_Save", "_Cancel");
    gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dlg), TRUE);
    if (self.nameFieldStringValue) {
        gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(dlg), [self.nameFieldStringValue UTF8String]);
    }

    _CRFileDialogState st = { g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL, NO, NO, NO, NO, NULL };
    g_signal_connect(dlg, "response", G_CALLBACK(_cr_file_chooser_response_cb), &st);
    gtk_native_dialog_show(GTK_NATIVE_DIALOG(dlg));
#endif
    _cr_file_dialog_run(&st, dlg);
    g_main_loop_unref(st.loop);
    g_clear_object(&st.cancellable);
    g_object_unref(dlg);
    g_fileDialogOpen = NO;

    if (st.singleFile) {
        gchar *p = g_file_get_path(st.singleFile);
        if (p) {
            _url =[NSURL fileURLWithPath:[NSString stringWithUTF8String:p]];
            g_free(p);
        }
        g_object_unref(st.singleFile);
    }
    return st.response;
}

- (NSModalResponse)runModal {
    return [self _runModalForWindow:nil];
}

- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse result))handler {
    NSModalResponse resp = [self _runModalForWindow:sheetWindow];
    if (handler) {
        handler(resp);
    }
}

@end

@implementation NSOpenPanel {
    NSMutableArray<NSURL *> *_urls;
}

+ (NSOpenPanel *)openPanel {
    NSOpenPanel *p = [[NSOpenPanel alloc] init];
    p.canChooseFiles = YES;
    p.canChooseDirectories = NO;
    p.allowsMultipleSelection = NO;
    return p;
}

- (NSArray<NSURL *> *)URLs { return _urls ? [_urls copy] : [NSArray array]; }

- (NSModalResponse)_runModalForWindow:(NSWindow *)parentWindow {
    if (g_fileDialogOpen) return NSModalResponseCancel;
    g_fileDialogOpen = YES;
    [NSApplication sharedApplication];
    _urls = [NSMutableArray array];
#if CR_GTK == 4
    GtkFileDialog *dlg = gtk_file_dialog_new();
    gtk_file_dialog_set_modal(dlg, TRUE);
    if (self.title) gtk_file_dialog_set_title(dlg, [self.title UTF8String]);

    GtkWindow *parent = _cr_file_dialog_parent(parentWindow);
    _CRFileDialogState st = {
        g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL,
        YES, (_canChooseDirectories && !_canChooseFiles), _allowsMultipleSelection, NO, NULL
    };
    st.cancellable = g_cancellable_new();
    if (st.isFolder) {
        gtk_file_dialog_select_folder(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else if (st.isMulti) {
        gtk_file_dialog_open_multiple(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else {
        gtk_file_dialog_open(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    }
#else
    GtkWindow *parent = _cr_file_dialog_parent(parentWindow);
    _CRFileDialogState st = {
        g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL,
        YES, (_canChooseDirectories && !_canChooseFiles), _allowsMultipleSelection, NO, NULL
    };
    GtkFileChooserNative *dlg = gtk_file_chooser_native_new(self.title ? [self.title UTF8String] : NULL, parent,
                                                            st.isFolder ? GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER
                                                                        : GTK_FILE_CHOOSER_ACTION_OPEN,
                                                            "_Open", "_Cancel");
    gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dlg), TRUE);
    if (st.isMulti && !st.isFolder) gtk_file_chooser_set_select_multiple(GTK_FILE_CHOOSER(dlg), TRUE);
    g_signal_connect(dlg, "response", G_CALLBACK(_cr_file_chooser_response_cb), &st);
    gtk_native_dialog_show(GTK_NATIVE_DIALOG(dlg));
#endif
    _cr_file_dialog_run(&st, dlg);
    g_main_loop_unref(st.loop);
    g_clear_object(&st.cancellable);
    g_object_unref(dlg);
    g_fileDialogOpen = NO;

    if (st.singleFile) {
        gchar *p = g_file_get_path(st.singleFile);
        if (p) {
            NSURL *u = [NSURL fileURLWithPath:[NSString stringWithUTF8String:p]];
            _url = u;
            [_urls addObject:u];
            g_free(p);
        }
        g_object_unref(st.singleFile);
    } else if (st.multiFiles) {
        guint n = g_list_model_get_n_items(st.multiFiles);
        for (guint i = 0; i < n; i++) {
            GFile *f = G_FILE(g_list_model_get_item(st.multiFiles, i));
            gchar *p = g_file_get_path(f);
            if (p) {
                NSURL *u = [NSURL fileURLWithPath:[NSString stringWithUTF8String:p]];
                if (!_url) _url = u;
                [_urls addObject:u];
                g_free(p);
            }
            g_object_unref(f);
        }
        g_object_unref(st.multiFiles);
    }
    return st.response;
}

- (NSModalResponse)runModal {
    return [self _runModalForWindow:nil];
}

- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse result))handler {
    NSModalResponse resp = [self _runModalForWindow:sheetWindow];
    if (handler) {
        handler(resp);
    }
}

@end

@interface NSImage (CRGenericIcons)
+ (NSImage *)_genericFolderIcon;
@end

/* "Show in File Manager": the freedesktop way is org.freedesktop.FileManager1.ShowItems(as uris, s startup_id) on the
   session bus, which shows all the items selected in their folders. Without a session bus, without a file manager which
   offers the service, or when the call fails, the folder is opened with the default handler (the parent folder of the
   first item, the item itself when it is a folder; never the file, that would start the program which plays it). */
static void _cr_workspace_call_done(GObject *conn, GAsyncResult *r, gpointer data) {
    /* the reply block, retained for this callback */
    void (^reply)(BOOL) = (__bridge_transfer void (^)(BOOL))data;
    GVariant *result = g_dbus_connection_call_finish(G_DBUS_CONNECTION(conn), r, NULL);
    if (result) g_variant_unref(result);
    reply(result != NULL);
}

static void _cr_workspace_bus_ready(GObject *source, GAsyncResult *res, gpointer data) {
    (void)source;
    /* {reply block, array of URIs}, retained for this callback */
    NSArray *pair = (__bridge_transfer NSArray *)data;
    void (^reply)(BOOL) = pair[0];
    GDBusConnection *bus = g_bus_get_finish(res, NULL);
    if (!bus) {
        reply(NO);
        return;
    }
    NSArray<NSString *> *list = pair[1];
    gchar **strv = g_new0(gchar *, list.count + 1);
    for (NSUInteger i = 0; i < list.count; i++) strv[i] = g_strdup([list[i] UTF8String]);
    GVariant *params = g_variant_new("(^ass)", strv, "");
    g_strfreev(strv);
    g_dbus_connection_call(bus, "org.freedesktop.FileManager1", "/org/freedesktop/FileManager1",
                           "org.freedesktop.FileManager1", "ShowItems", params, NULL, G_DBUS_CALL_FLAGS_NONE, 2000, NULL,
                           _cr_workspace_call_done, (__bridge_retained void *)[reply copy]);
    g_object_unref(bus);
}

void _CRWorkspaceDBusShowItems(NSArray<NSString *> *uris, void (^reply)(BOOL ok)) {
    g_bus_get(G_BUS_TYPE_SESSION, NULL, _cr_workspace_bus_ready, (__bridge_retained void *)@[ [reply copy], [uris copy] ]);
}

void _CRWorkspaceShowItems(NSArray<NSURL *> *urls, void (^call)(NSArray<NSString *> *uris, void (^reply)(BOOL ok)),
                           void (^open)(NSString *uri)) {
    NSMutableArray<NSString *> *uris = [NSMutableArray array];
    NSString *folder = nil; /* what the fallback opens */
    NSString *other = nil;  /* the first URL which is not a file, when there is no file */
    for (NSURL *url in urls) {
        const char *path = url.isFileURL ? url.path.UTF8String : NULL;
        if (!path) {
            if (!other && url.absoluteString.length > 0) other = url.absoluteString;
            continue;
        }
        gchar *uri = g_filename_to_uri(path, NULL, NULL);
        if (!uri) continue;
        [uris addObject:@(uri)];
        g_free(uri);
        if (!folder) {
            gchar *dir = g_file_test(path, G_FILE_TEST_IS_DIR) ? g_strdup(path) : g_path_get_dirname(path);
            gchar *dirUri = g_filename_to_uri(dir, NULL, NULL);
            if (dirUri) folder = @(dirUri);
            g_free(dirUri);
            g_free(dir);
        }
    }
    if (!open) {
        open = ^(NSString *uri) { _cr_gtk_open_uri(NULL, [uri UTF8String]); };
    }
    if (uris.count == 0) {
        if (other) open(other);
        return;
    }
    if (!call) call = ^(NSArray<NSString *> *list, void (^reply)(BOOL)) { _CRWorkspaceDBusShowItems(list, reply); };
    void (^fallback)(NSString *) = [open copy];
    NSString *target = folder;
    call(uris, ^(BOOL ok) {
        if (!ok && target) fallback(target);
    });
}

@implementation NSWorkspace

+ (NSWorkspace *)sharedWorkspace {
    static NSWorkspace *shared = nil;
    if (!shared) shared = [[NSWorkspace alloc] init];
    return shared;
}

- (BOOL)openURL:(NSURL *)url {
    if (!url || !url.absoluteString) return NO;
    _cr_gtk_open_uri(NULL, [url.absoluteString UTF8String]);
    return YES;
}

- (NSImage *)iconForFileType:(NSString *)fileType {
    if (!fileType || [fileType isEqualToString:@"public.folder"] || [fileType isEqualToString:@"fldr"]) {
        return [NSImage _genericFolderIcon];
    }
    return [NSImage imageWithSystemSymbolName:fileType accessibilityDescription:nil]
        ?: [NSImage imageWithSystemSymbolName:@"doc" accessibilityDescription:nil];
}

- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs {
    _CRWorkspaceShowItems(fileURLs, nil, nil);
}

- (void)recycleURLs:(NSArray<NSURL *> *)URLs
  completionHandler:(void (^)(NSDictionary<NSURL *, NSURL *> *newURLs, NSError *error))handler {
    for (NSURL *u in URLs) {
        if (u.path) [[NSFileManager defaultManager] removeItemAtPath:u.path error:NULL];
    }
    if (handler) handler(@{}, nil);
}

@end

/* --- NSColorPanel (GTK4 GtkColorDialog) --- */

#if CR_GTK == 3
/* CR-GTK3-STUB (6.7): a GtkColorChooserDialog, shown at once; the answer comes with "response" */
static void _cr_color_panel_response_cb(GtkDialog *dialog, gint response, gpointer user_data) {
    NSColorPanel *panel = (__bridge NSColorPanel *)user_data;
    if (response == GTK_RESPONSE_OK) {
        GdkRGBA rgba;
        gtk_color_chooser_get_rgba(GTK_COLOR_CHOOSER(dialog), &rgba);
        panel.color = [NSColor colorWithRed:rgba.red green:rgba.green blue:rgba.blue alpha:rgba.alpha];
        id target = panel.target;
        SEL act = panel.action;
        if (target && act) {
            IMP imp = class_getMethodImplementation(object_getClass(target), act);
            if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, panel);
        }
    }
    gtk_widget_destroy(GTK_WIDGET(dialog));
}
#else
static void _cr_color_panel_chosen_cb(GObject *src, GAsyncResult *res, gpointer user_data) {
    NSColorPanel *panel = (__bridge NSColorPanel *)user_data;
    GdkRGBA *rgba = gtk_color_dialog_choose_rgba_finish(GTK_COLOR_DIALOG(src), res, NULL);
    if (rgba) {
        panel.color = [NSColor colorWithRed:rgba->red green:rgba->green blue:rgba->blue alpha:rgba->alpha];
        gdk_rgba_free(rgba);
        id target = panel.target;
        SEL act = panel.action;
        if (target && act) {
            IMP imp = class_getMethodImplementation(object_getClass(target), act);
            if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, panel);
        }
    }
}
#endif

@implementation NSColorPanel

+ (NSColorPanel *)sharedColorPanel {
    static NSColorPanel *shared = nil;
    if (!shared) {
        shared = [[NSColorPanel alloc] initWithContentRect:NSMakeRect(0, 0, 240, 240)
                                                 styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
        shared.color = [NSColor whiteColor];
        shared.showsAlpha = YES;
    }
    return shared;
}

- (void)orderFront:(id)sender {
    (void)sender;
#if CR_GTK == 4
    GtkColorDialog *dlg = gtk_color_dialog_new();
    gtk_color_dialog_set_with_alpha(dlg, _showsAlpha ? TRUE : FALSE);
    GdkRGBA initial = {
        (float)(_color ? _color.redComponent : 1.0),
        (float)(_color ? _color.greenComponent : 1.0),
        (float)(_color ? _color.blueComponent : 1.0),
        (float)(_color ? _color.alphaComponent : 1.0)
    };
    gtk_color_dialog_choose_rgba(dlg, NULL, &initial, NULL, _cr_color_panel_chosen_cb, (__bridge void *)self);
    g_object_unref(dlg);
#else
    GtkWidget *dlg = gtk_color_chooser_dialog_new(NULL, NULL);
    gtk_color_chooser_set_use_alpha(GTK_COLOR_CHOOSER(dlg), _showsAlpha ? TRUE : FALSE);
    GdkRGBA initial = {
        (float)(_color ? _color.redComponent : 1.0),
        (float)(_color ? _color.greenComponent : 1.0),
        (float)(_color ? _color.blueComponent : 1.0),
        (float)(_color ? _color.alphaComponent : 1.0)
    };
    gtk_color_chooser_set_rgba(GTK_COLOR_CHOOSER(dlg), &initial);
    g_signal_connect(dlg, "response", G_CALLBACK(_cr_color_panel_response_cb), (__bridge void *)self);
    gtk_window_present(GTK_WINDOW(dlg));
#endif
}

@end
