/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The GTK side of the workspace (NSWorkspace.m, backend/_crb_workspace.h) */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_workspace.h"
#include <dirent.h>
#include <errno.h>
#include <sys/stat.h>
#include <unistd.h>

/* --- The trash (the freedesktop one, through GIO) --- */

/* Looks in the trash directory `trash` for the entry which is the file `moved` and came from `path`. g_file_trash does
   not say where an item went; it is renamed there, so it has the same inode, and its .trashinfo file names the path it
   had (relative to the top folder of the volume in a trash of that volume). */
static NSString *_cr_find_in_trash(const char *trash, const char *path, const struct stat *moved) {
    char *files = g_build_filename(trash, "files", NULL);
    DIR *dir = opendir(files);
    NSString *found = nil;
    struct dirent *entry;
    while (dir && !found && (entry = readdir(dir))) {
        char *item = g_build_filename(files, entry->d_name, NULL);
        struct stat s;
        if (lstat(item, &s) == 0 && s.st_dev == moved->st_dev && s.st_ino == moved->st_ino) {
            char *name = g_strconcat(entry->d_name, ".trashinfo", NULL);
            char *info = g_build_filename(trash, "info", name, NULL);
            GKeyFile *keys = g_key_file_new();
            if (g_key_file_load_from_file(keys, info, G_KEY_FILE_NONE, NULL)) {
                char *stored = g_key_file_get_string(keys, "Trash Info", "Path", NULL);
                char *original = stored ? g_uri_unescape_string(stored, NULL) : NULL;
                if (original && g_str_has_suffix(path, original)) {
                    size_t before = strlen(path) - strlen(original);
                    if (before == 0 || (original[0] != '/' && path[before - 1] == '/')) found = @(item);
                }
                g_free(original);
                g_free(stored);
            }
            g_key_file_free(keys);
            g_free(info);
            g_free(name);
        }
        g_free(item);
    }
    if (dir) closedir(dir);
    g_free(files);
    return found;
}

/* The place of a trashed item: in the user's trash, or in one of the volume it is on */
static NSString *_cr_trashed_path(const char *path, const struct stat *moved) {
    char *home = _CRSystemTrashDirectory();
    NSString *found = _cr_find_in_trash(home, path, moved);
    g_free(home);
    if (found) return found;

    /* the top folder of the volume: the outermost parent on the same device */
    char *top = g_path_get_dirname(path);
    for (;;) {
        char *parent = g_path_get_dirname(top);
        struct stat s;
        if (strcmp(parent, top) == 0 || _CRSystemStat(parent, &s) != 0 || s.st_dev != moved->st_dev) {
            g_free(parent);
            break;
        }
        g_free(top);
        top = parent;
    }
    char user[32];
    g_snprintf(user, sizeof(user), "%lu", (unsigned long)getuid());
    char *shared = g_build_filename(top, ".Trash", user, NULL);
    found = _cr_find_in_trash(shared, path, moved);
    g_free(shared);
    if (!found) {
        char *name = g_strconcat(".Trash-", user, NULL);
        char *own = g_build_filename(top, name, NULL);
        found = _cr_find_in_trash(own, path, moved);
        g_free(own);
        g_free(name);
    }
    g_free(top);
    return found;
}

NSInteger _crb_workspace_trash_item(NSString *path, NSString **newPath) {
    *newPath = nil;
    const char *p = path.UTF8String;
    struct stat before;
    if (_CRSystemStat(p, &before) != 0) {
        return errno == ENOENT || errno == ENOTDIR ? _CRTrashNoSuchFile
            : errno == EACCES ? _CRTrashNoPermission : _CRTrashFailed;
    }
    GFile *file = g_file_new_for_path(p);
    /* GIO resolves ".." in the text of a path, which after a symbolic link can name another file */
    char *canonical = g_file_get_path(file);
    struct stat same;
    NSInteger result = _CRTrashFailed;
    if (canonical && _CRSystemStat(canonical, &same) == 0 && same.st_dev == before.st_dev &&
        same.st_ino == before.st_ino) {
        GError *error = NULL;
        if (_CRSystemTrash(file, &error)) {
            result = 0;
            *newPath = _cr_trashed_path(canonical, &before);
        } else if (error->domain == G_IO_ERROR) {
            switch (error->code) {
            case G_IO_ERROR_NOT_FOUND: result = _CRTrashNoSuchFile; break;
            case G_IO_ERROR_PERMISSION_DENIED: result = _CRTrashNoPermission; break;
            case G_IO_ERROR_READ_ONLY: result = _CRTrashReadOnlyVolume; break;
            case G_IO_ERROR_NOT_SUPPORTED: result = _CRTrashUnsupported; break;
            default: break;
            }
        }
        g_clear_error(&error);
    }
    g_free(canonical);
    g_object_unref(file);
    return result;
}

/* "Show in File Manager": the freedesktop way is org.freedesktop.FileManager1.ShowItems(as uris, s startup_id) on the
   session bus, which shows the items selected in their folders. How many windows that opens is up to the file manager:
   Nautilus and Nemo open one for each item, also for several items of the same folder (AppKit opens one for each
   folder, with all its items selected). Without a session bus, without a file manager which offers the service, or when
   the call fails, the folder is opened with the default handler (the parent folder of the first item, the item itself
   when it is a folder; never the file, that would start the program which plays it). */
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

BOOL _crb_workspace_open_url(NSString *url) {
    _cr_gtk_open_uri(NULL, [url UTF8String]);
    return YES;
}

void _crb_workspace_show_items(NSArray<NSURL *> *urls) {
    _CRWorkspaceShowItems(urls, nil, nil);
}
