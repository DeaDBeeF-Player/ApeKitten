/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The GTK side of the workspace (NSWorkspace.m, backend/_crb_workspace.h) */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_workspace.h"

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
        open = ^(NSString *uri) { _crb_workspace_open_url(uri); };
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

void _crb_workspace_open_url(NSString *url) {
    _cr_gtk_open_uri(NULL, [url UTF8String]);
}

void _crb_workspace_show_items(NSArray<NSURL *> *urls) {
    _CRWorkspaceShowItems(urls, nil, nil);
}
