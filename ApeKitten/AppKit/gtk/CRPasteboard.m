/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The GTK side of the pasteboards (NSPasteboard.m, backend/_crb_pasteboard.h): the general pasteboard on the clipboard
 * of the default display (GTK 3: GtkClipboard, GTK 4: GdkClipboard with content providers).
 *
 * What goes out: the private format "application/x-apekitten-pasteboard" holds everything, so nothing is lost between
 * programs of this library: "CRPB", the number of items, and for each item the number of its types and for each type
 * the length and bytes of its name and of its data (all numbers 32 bits, the same as on Windows). Other programs get
 * the file URLs of the items as text/uri-list (RFC 2483), x-special/gnome-copied-files and
 * application/x-kde-cutselection, and the text of the items (or, with only files, their paths) as text.
 *
 * What comes in: the private format when it is there, else the files of text/uri-list or x-special/gnome-copied-files
 * ("cut" is a copy here) as file URL items, and the text.
 *
 * The clipboard is served by this process while it holds it, also after the code which wrote it has returned; the data
 * lives in the offer. A clipboard manager is asked to keep it at exit when there is one.
 */

#import <AppKit/AppKit.h>
#import "_cr_gtk.h"
#import "../backend/_crb_pasteboard.h"
#import <stdlib.h>
#import <string.h>
#import <unistd.h>

#define CR_MIME_PRIVATE "application/x-apekitten-pasteboard"
#define CR_MIME_URIS "text/uri-list"
#define CR_MIME_GNOME "x-special/gnome-copied-files"
#define CR_MIME_KDE "application/x-kde-cutselection"

/* How long a read from another program may take */
#define CR_READ_TIMEOUT_US (3 * G_USEC_PER_SEC)

/* --- The items as formats, and back --- */

static NSData *cr_utf8(NSString *string) {
    const char *s = string.UTF8String ?: "";
    return [NSData dataWithBytes:s length:strlen(s)];
}

static NSString *cr_text_of(NSData *data) {
    if (!data.length) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

/* Bytes which grow */
typedef struct {
    uint8_t *bytes;
    size_t length, capacity;
    BOOL failed;
} CRBuffer;

static void cr_put(CRBuffer *out, const void *bytes, size_t length) {
    if (out->failed || !length) return;
    if (length > out->capacity - out->length) {
        size_t capacity = (out->length + length) * 2;
        uint8_t *grown = realloc(out->bytes, capacity);
        if (!grown) {
            out->failed = YES;
            return;
        }
        out->bytes = grown;
        out->capacity = capacity;
    }
    memcpy(out->bytes + out->length, bytes, length);
    out->length += length;
}

static void cr_put_number(CRBuffer *out, NSUInteger number) {
    uint32_t n = (uint32_t)number;
    cr_put(out, &n, sizeof(n));
}

static NSData *cr_encode_private(NSArray<_CRPasteboardItemData *> *items) {
    CRBuffer out = { 0 };
    cr_put(&out, "CRPB", 4);
    cr_put_number(&out, items.count);
    for (_CRPasteboardItemData *item in items) {
        cr_put_number(&out, item.count);
        for (NSString *type in item) {
            const char *name = type.UTF8String;
            NSData *data = item[type];
            cr_put_number(&out, strlen(name));
            cr_put(&out, name, strlen(name));
            cr_put_number(&out, data.length);
            cr_put(&out, data.bytes, data.length);
        }
    }
    NSData *data = out.failed ? nil : [NSData dataWithBytes:out.bytes length:out.length];
    free(out.bytes);
    return data;
}

static BOOL cr_get_number(NSData *data, size_t *at, uint32_t *number) {
    if (data.length - *at < sizeof(*number)) return NO;
    memcpy(number, (const uint8_t *)data.bytes + *at, sizeof(*number));
    *at += sizeof(*number);
    return YES;
}

static NSData *cr_get_data(NSData *data, size_t *at) {
    uint32_t length;
    if (!cr_get_number(data, at, &length) || data.length - *at < length) return nil;
    NSData *part = [NSData dataWithBytes:(const uint8_t *)data.bytes + *at length:length];
    *at += length;
    return part;
}

/* What another process has written: nil unless it is whole */
static NSArray<_CRPasteboardItemData *> *cr_decode_private(NSData *data) {
    size_t at = 4;
    uint32_t count, types;
    if (data.length < 8 || memcmp(data.bytes, "CRPB", 4) != 0 || !cr_get_number(data, &at, &count)) return nil;
    NSMutableArray<_CRPasteboardItemData *> *items = [NSMutableArray array];
    for (uint32_t i = 0; i < count; i++) {
        if (!cr_get_number(data, &at, &types)) return nil;
        NSMutableDictionary<NSString *, NSData *> *item = [NSMutableDictionary dictionary];
        for (uint32_t t = 0; t < types; t++) {
            NSData *name = cr_get_data(data, &at);
            NSData *value = name ? cr_get_data(data, &at) : nil;
            NSString *type = value ? [[NSString alloc] initWithData:name encoding:NSUTF8StringEncoding] : nil;
            if (!type) return nil;
            item[type] = value;
        }
        [items addObject:item];
    }
    return items;
}

/* The file URLs of the items, as the strings which go out */
static NSArray<NSString *> *cr_file_urls(NSArray<_CRPasteboardItemData *> *items) {
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    for (_CRPasteboardItemData *item in items) {
        NSString *string = cr_text_of(item[NSPasteboardTypeFileURL]);
        NSURL *url = string.length ? [NSURL URLWithString:string] : nil;
        if (url.isFileURL && url.path.length) {
            [urls addObject:string];
            continue;
        }
        NSData *names = item[NSFilenamesPboardType];
        id list = names ? [NSKeyedUnarchiver unarchiveObjectWithData:names] : nil;
        for (id name in [list isKindOfClass:[NSArray class]] ? (NSArray *)list : @[]) {
            NSURL *file = [name isKindOfClass:[NSString class]] ? [NSURL fileURLWithPath:name] : nil;
            if (file.absoluteString) [urls addObject:file.absoluteString];
        }
    }
    return urls;
}

/* The text which goes out: the text of the items, a line each; without any, the paths of the files */
static NSString *cr_text_out(NSArray<_CRPasteboardItemData *> *items, NSArray<NSString *> *urls) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    BOOL any = NO;
    for (_CRPasteboardItemData *item in items) {
        NSData *data = item[NSPasteboardTypeString];
        if (!data) continue;
        any = YES;
        [lines addObject:cr_text_of(data) ?: @""];
    }
    if (any) return [lines componentsJoinedByString:@"\n"];
    for (NSString *string in urls) {
        NSString *path = [NSURL URLWithString:string].path;
        if (path) [lines addObject:path];
    }
    return lines.count ? [lines componentsJoinedByString:@"\n"] : nil;
}

/* What an offer of the clipboard holds */
@interface CRClipboardOffer : NSObject
@property(nonatomic, strong) NSData *privateData, *uris, *gnome, *kde;
@property(nonatomic, strong) NSString *text;
@end
@implementation CRClipboardOffer
@end

static CRClipboardOffer *cr_make_offer(NSArray<_CRPasteboardItemData *> *items) {
    CRClipboardOffer *offer = [[CRClipboardOffer alloc] init];
    offer.privateData = cr_encode_private(items);
    NSArray<NSString *> *urls = cr_file_urls(items);
    if (urls.count) {
        offer.uris = cr_utf8([[urls componentsJoinedByString:@"\r\n"] stringByAppendingString:@"\r\n"]);
        offer.gnome = cr_utf8([@"copy\n" stringByAppendingString:[urls componentsJoinedByString:@"\n"]]);
        offer.kde = cr_utf8(@"0");
    }
    offer.text = cr_text_out(items, urls);
    return offer;
}

/* The file URL string of a line of a URI list: nil unless it is a file */
static NSString *cr_file_url_of_line(NSString *line) {
    line = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!line.length || [line hasPrefix:@"#"] || ![line.lowercaseString hasPrefix:@"file:"]) return nil;
    NSURL *url = [NSURL URLWithString:line]; /* (what is not encoded, as some programs write it, gets encoded) */
    if (!url.isFileURL || !url.path.length) return nil;
    return [NSURL fileURLWithPath:url.path].absoluteString;
}

/* The items which a clipboard stands for: `has` tells whether it offers a format, `fetch` returns the bytes of one,
   `fetchText` its text */
static NSArray<_CRPasteboardItemData *> *cr_items_in(BOOL (^has)(const char *), NSData * (^fetch)(const char *),
                                                     NSString * (^fetchText)(void)) {
    if (has(CR_MIME_PRIVATE)) {
        NSData *data = fetch(CR_MIME_PRIVATE);
        NSArray<_CRPasteboardItemData *> *own = data ? cr_decode_private(data) : nil;        if (own) return own;
    }
    NSMutableArray<NSMutableDictionary<NSString *, NSData *> *> *items = [NSMutableArray array];
    NSString *list = nil;
    if (has(CR_MIME_URIS)) list = cr_text_of(fetch(CR_MIME_URIS));
    if (!list && has(CR_MIME_GNOME)) {
        list = cr_text_of(fetch(CR_MIME_GNOME));
        /* the first line is "copy" or "cut" */
        if (list && ([list hasPrefix:@"copy"] || [list hasPrefix:@"cut"])) {
            NSRange nl = [list rangeOfString:@"\n"];
            list = nl.location == NSNotFound ? @"" : [list substringFromIndex:nl.location + 1];
        }
    }
    list = [list stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    list = [list stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    for (NSString *line in list ? [list componentsSeparatedByString:@"\n"] : @[]) {
        NSString *url = cr_file_url_of_line(line);
        if (!url) continue;
        NSMutableDictionary<NSString *, NSData *> *item = [NSMutableDictionary dictionary];
        item[NSPasteboardTypeFileURL] = cr_utf8(url);
        [items addObject:item];
    }
    if (!items.count) {
        NSString *text = fetchText();
        if (text) {
            NSMutableDictionary<NSString *, NSData *> *item = [NSMutableDictionary dictionary];
            item[NSPasteboardTypeString] = cr_utf8(text);
            [items addObject:item];
        }
    }
    return items;
}

/* --- The clipboard --- */

static unsigned long g_sequence = 0; /* counts the changes of the clipboard */
static BOOL cr_exit_registered = NO;

static void cr_store_at_exit(void);

/* Emptying the clipboard waits for the main loop and is dropped when something is put there meanwhile: "clear, then
   write" is the usual way to write a pasteboard, and the display server answers an owner of nothing and a new owner
   in the wrong order when they come at once */
static unsigned cr_generation = 0;
static void cr_clear_now(void);

static gboolean cr_clear_idle(gpointer data) {
    if (GPOINTER_TO_UINT(data) == cr_generation) cr_clear_now();
    return G_SOURCE_REMOVE;
}

static void cr_clear_later(void) {
    g_idle_add(cr_clear_idle, GUINT_TO_POINTER(cr_generation));
}

#if CR_GTK == 3

enum { CR_INFO_PRIVATE, CR_INFO_URIS, CR_INFO_GNOME, CR_INFO_KDE, CR_INFO_TEXT };

static void *g_current = NULL; /* the offer which is on the clipboard now (a retained CRClipboardOffer) */
static BOOL g_owned = NO;      /* this process holds the clipboard with it */

static void cr_owner_change(GtkClipboard *clip, GdkEventOwnerChange *event, gpointer data) {
    (void)clip; (void)event; (void)data;
    g_sequence++;
}

static GtkClipboard *cr_clipboard(void) {
    GdkDisplay *disp = gdk_display_get_default();
    if (!disp) return NULL;
    GtkClipboard *clip = gtk_clipboard_get_default(disp);
    static GtkClipboard *connected = NULL;
    if (clip && clip != connected) {
        g_signal_connect(clip, "owner-change", G_CALLBACK(cr_owner_change), NULL);
        connected = clip;
    }
    return clip;
}

static void cr_get_func(GtkClipboard *clip, GtkSelectionData *selection, guint info, gpointer data) {
    (void)clip;
    CRClipboardOffer *offer = (__bridge CRClipboardOffer *)data;
    NSData *bytes = nil;
    switch (info) {
    case CR_INFO_PRIVATE: bytes = offer.privateData; break;
    case CR_INFO_URIS: bytes = offer.uris; break;
    case CR_INFO_GNOME: bytes = offer.gnome; break;
    case CR_INFO_KDE: bytes = offer.kde; break;
    default:
        if (offer.text) gtk_selection_data_set_text(selection, offer.text.UTF8String, -1);
        return;
    }
    if (bytes) {
        gtk_selection_data_set(selection, gtk_selection_data_get_target(selection), 8, bytes.bytes,
                               (gint)bytes.length);
    }
}

static void cr_clear_func(GtkClipboard *clip, gpointer data) {
    (void)clip;
    if (data == g_current) {
        g_current = NULL;
        g_owned = NO;
    }
    CRClipboardOffer *offer = (__bridge_transfer CRClipboardOffer *)data;
    (void)offer;
}

static void cr_clear_now(void) {
    GtkClipboard *clip = cr_clipboard();
    if (clip && g_owned) gtk_clipboard_clear(clip);
}

void _crb_pasteboard_write(NSArray<_CRPasteboardItemData *> *items) {
    GtkClipboard *clip = cr_clipboard();
    if (!clip) return;
    cr_generation++;
    if (!items.count) {
        cr_clear_later();
        return;
    }
    CRClipboardOffer *offer = cr_make_offer(items);
    GtkTargetList *list = gtk_target_list_new(NULL, 0);
    gtk_target_list_add(list, gdk_atom_intern_static_string(CR_MIME_PRIVATE), 0, CR_INFO_PRIVATE);
    if (offer.uris) {
        gtk_target_list_add(list, gdk_atom_intern_static_string(CR_MIME_URIS), 0, CR_INFO_URIS);
        gtk_target_list_add(list, gdk_atom_intern_static_string(CR_MIME_GNOME), 0, CR_INFO_GNOME);
        gtk_target_list_add(list, gdk_atom_intern_static_string(CR_MIME_KDE), 0, CR_INFO_KDE);
    }
    if (offer.text) gtk_target_list_add_text_targets(list, CR_INFO_TEXT);
    gint count = 0;
    GtkTargetEntry *table = gtk_target_table_new_from_list(list, &count);
    void *retained = (__bridge_retained void *)offer;
    /* (setting it again calls the clear function of the old offer first, which then is not the current one) */
    g_current = retained;
    gboolean ok = gtk_clipboard_set_with_data(clip, table, (guint)count, cr_get_func, cr_clear_func, retained);
    gtk_target_table_free(table, count);
    gtk_target_list_unref(list);
    if (!ok) {
        g_current = NULL;
        g_owned = NO;
        (void)(__bridge_transfer CRClipboardOffer *)retained;
        return;
    }
    g_owned = YES;
    gtk_clipboard_set_can_store(clip, NULL, 0);
    if (!cr_exit_registered) {
        cr_exit_registered = YES;
        atexit(cr_store_at_exit);
    }
}

NSArray<_CRPasteboardItemData *> *_crb_pasteboard_read(void) {
    GtkClipboard *clip = cr_clipboard();
    if (!clip || g_owned) return nil;
    GdkAtom *atoms = NULL;
    gint n = 0;
    NSMutableArray<NSString *> *formats = [NSMutableArray array];
    if (gtk_clipboard_wait_for_targets(clip, &atoms, &n)) {
        for (gint i = 0; i < n; i++) {
            gchar *name = gdk_atom_name(atoms[i]);
            if (name) [formats addObject:[NSString stringWithUTF8String:name]];
            g_free(name);
        }
        g_free(atoms);
    }
    return cr_items_in(
        ^BOOL(const char *mime) { return [formats containsObject:[NSString stringWithUTF8String:mime]]; },
        ^NSData *(const char *mime) {
            GtkSelectionData *selection = gtk_clipboard_wait_for_contents(clip, gdk_atom_intern(mime, FALSE));
            if (!selection) return nil;
            gint length = gtk_selection_data_get_length(selection);
            NSData *data = length >= 0 ? [NSData dataWithBytes:gtk_selection_data_get_data(selection)
                                                         length:(NSUInteger)length]
                                       : nil;
            gtk_selection_data_free(selection);
            return data;
        },
        ^NSString *(void) {
            if (!gtk_clipboard_wait_is_text_available(clip)) return nil;
            gchar *text = gtk_clipboard_wait_for_text(clip);
            NSString *string = text ? [NSString stringWithUTF8String:text] : nil;
            g_free(text);
            return string.length ? string : nil;
        });
}

unsigned long _crb_pasteboard_sequence(void) {
    cr_clipboard();
    return g_sequence;
}

static void cr_store_at_exit(void) {
    GtkClipboard *clip = g_owned ? cr_clipboard() : NULL;
    if (clip) gtk_clipboard_store(clip);
}

#else /* GTK 4 */

static GdkContentProvider *g_provider = NULL; /* what this process has put on the clipboard (a reference) */

static void cr_changed(GdkClipboard *clip, gpointer data) {
    (void)clip; (void)data;
    g_sequence++;
}

static GdkClipboard *cr_clipboard(void) {
    GdkDisplay *disp = gdk_display_get_default();
    if (!disp) return NULL;
    GdkClipboard *clip = gdk_display_get_clipboard(disp);
    static GdkClipboard *connected = NULL;
    if (clip && clip != connected) {
        g_signal_connect(clip, "changed", G_CALLBACK(cr_changed), NULL);
        connected = clip;
    }
    return clip;
}

/* This process holds the clipboard with what it has put there (not when a text widget has copied since) */
static BOOL cr_owned(GdkClipboard *clip) {
    return g_provider && gdk_clipboard_get_content(clip) == g_provider;
}

static void cr_add_bytes(GdkContentProvider **providers, int *n, const char *mime, NSData *data) {
    if (!data) return;
    GBytes *bytes = g_bytes_new(data.bytes, data.length);
    providers[(*n)++] = gdk_content_provider_new_for_bytes(mime, bytes);
    g_bytes_unref(bytes);
}

static void cr_clear_now(void) {
    GdkClipboard *clip = cr_clipboard();
    if (clip && cr_owned(clip)) gdk_clipboard_set_content(clip, NULL);
}

void _crb_pasteboard_write(NSArray<_CRPasteboardItemData *> *items) {
    GdkClipboard *clip = cr_clipboard();
    if (!clip) return;
    cr_generation++;
    if (!items.count) {
        cr_clear_later();
        return;
    }
    CRClipboardOffer *offer = cr_make_offer(items);
    GdkContentProvider *providers[6];
    int n = 0;
    cr_add_bytes(providers, &n, CR_MIME_PRIVATE, offer.privateData);
    cr_add_bytes(providers, &n, CR_MIME_URIS, offer.uris);
    cr_add_bytes(providers, &n, CR_MIME_GNOME, offer.gnome);
    cr_add_bytes(providers, &n, CR_MIME_KDE, offer.kde);
    if (offer.text) providers[n++] = gdk_content_provider_new_typed(G_TYPE_STRING, offer.text.UTF8String);
    GdkContentProvider *all = gdk_content_provider_new_union(providers, (gsize)n);
    if (g_provider) g_object_unref(g_provider);
    g_provider = all; /* (the reference is ours; the clipboard takes its own) */
    gdk_clipboard_set_content(clip, all);
    if (!cr_exit_registered) {
        cr_exit_registered = YES;
        atexit(cr_store_at_exit);
    }
}

/* One read from the clipboard, in the main loop; the state is freed by whoever comes last, so that a slow program
   does not leave the call hanging, and its answer does not touch what has gone */
typedef struct {
    gboolean done, abandoned;
    GInputStream *stream;
    GOutputStream *memory;
    gboolean ok;
} CRRead;

static void cr_read_release(CRRead *r) {
    if (r->stream) g_object_unref(r->stream);
    if (r->memory) g_object_unref(r->memory);
    g_free(r);
}

static void cr_read_done(GObject *source, GAsyncResult *result, gpointer data) {
    CRRead *r = data;
    GError *error = NULL;
    r->stream = gdk_clipboard_read_finish(GDK_CLIPBOARD(source), result, NULL, &error);
    g_clear_error(&error);
    r->done = TRUE;
    if (r->abandoned) cr_read_release(r);
}

static void cr_splice_done(GObject *source, GAsyncResult *result, gpointer data) {
    CRRead *r = data;
    GError *error = NULL;
    r->ok = g_output_stream_splice_finish(G_OUTPUT_STREAM(source), result, &error) >= 0;
    g_clear_error(&error);
    r->done = TRUE;
    if (r->abandoned) cr_read_release(r);
}

static gboolean cr_spin(CRRead *r, gint64 deadline) {
    while (!r->done && g_get_monotonic_time() < deadline) {
        if (!g_main_context_iteration(NULL, FALSE)) usleep(500);
    }
    return r->done;
}

/* The bytes of the first of the formats which the clipboard has; nil when none, or the other side is too slow */
static NSData *cr_read_bytes(GdkClipboard *clip, const char *const *mimes) {
    gint64 deadline = g_get_monotonic_time() + CR_READ_TIMEOUT_US;
    GCancellable *cancel = g_cancellable_new();
    CRRead *r = g_new0(CRRead, 1);
    gdk_clipboard_read_async(clip, (const char **)mimes, G_PRIORITY_DEFAULT, cancel, cr_read_done, r);
    NSData *result = nil;
    if (!cr_spin(r, deadline) || !r->stream) {
        if (r->done) cr_read_release(r);
        else {
            g_cancellable_cancel(cancel);
            r->abandoned = TRUE;
        }
        g_object_unref(cancel);
        return nil;
    }
    r->done = FALSE;
    r->memory = g_memory_output_stream_new_resizable();
    g_output_stream_splice_async(r->memory, r->stream,
                                 G_OUTPUT_STREAM_SPLICE_CLOSE_SOURCE | G_OUTPUT_STREAM_SPLICE_CLOSE_TARGET,
                                 G_PRIORITY_DEFAULT, cancel, cr_splice_done, r);
    if (!cr_spin(r, deadline)) {
        g_cancellable_cancel(cancel);
        r->abandoned = TRUE;
    } else {
        if (r->ok) {
            GBytes *bytes = g_memory_output_stream_steal_as_bytes(G_MEMORY_OUTPUT_STREAM(r->memory));
            result = [NSData dataWithBytes:g_bytes_get_data(bytes, NULL) length:g_bytes_get_size(bytes)];            g_bytes_unref(bytes);
        }
        cr_read_release(r);
    }
    g_object_unref(cancel);
    return result;
}

NSArray<_CRPasteboardItemData *> *_crb_pasteboard_read(void) {
    GdkClipboard *clip = cr_clipboard();
    if (!clip || cr_owned(clip)) return nil;
    GdkContentFormats *formats = gdk_clipboard_get_formats(clip);
    return cr_items_in(
        ^BOOL(const char *mime) { return gdk_content_formats_contain_mime_type(formats, mime); },
        ^NSData *(const char *mime) {
            const char *mimes[] = { mime, NULL };
            return cr_read_bytes(clip, mimes);
        },
        ^NSString *(void) {
            if (!gdk_content_formats_contain_gtype(formats, G_TYPE_STRING)) return nil;
            const char *mimes[] = { "text/plain;charset=utf-8", "text/plain", NULL };
            NSString *string = cr_text_of(cr_read_bytes(clip, mimes));
            return string.length ? string : nil;
        });
}

unsigned long _crb_pasteboard_sequence(void) {
    cr_clipboard();
    return g_sequence;
}

static void cr_store_done(GObject *source, GAsyncResult *result, gpointer data) {
    GError *error = NULL;
    gdk_clipboard_store_finish(GDK_CLIPBOARD(source), result, &error);
    g_clear_error(&error);
    *(gboolean *)data = TRUE;
}

static void cr_store_at_exit(void) {
    GdkClipboard *clip = cr_clipboard();
    if (!clip || !cr_owned(clip)) return;
    static gboolean done;
    done = FALSE;
    gdk_clipboard_store_async(clip, G_PRIORITY_DEFAULT, NULL, cr_store_done, &done);
    gint64 deadline = g_get_monotonic_time() + G_USEC_PER_SEC / 2;
    while (!done && g_get_monotonic_time() < deadline) {
        if (!g_main_context_iteration(NULL, FALSE)) usleep(500);
    }
}

#endif
