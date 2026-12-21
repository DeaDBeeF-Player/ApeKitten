/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The pasteboards, on every backend: a program's own class as a keyed archive next to file URLs, what is read back
 * (objects of a class, URLs, the filenames type), the questions about the types, the pasteboard of a class which
 * decodes its data as another class (as a program which keeps a blob does), a private pasteboard apart from the general
 * one, and the text of the general one. Suite "pasteboard" (--suite=pasteboard), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifndef _WIN32
#import "gtk_test_helpers.h"
#endif

static NSString *const kTrackType = @"test.pasteboard.track";
static NSString *const kBlobType = @"test.pasteboard.blob";

@interface PBTrack : NSObject <NSPasteboardReading, NSPasteboardWriting, NSSecureCoding> {
@public
    NSInteger number;
}
@end

@implementation PBTrack
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) number = [coder decodeIntegerForKey:@"number"];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeInteger:number forKey:@"number"]; }
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)board { return @[ kTrackType ]; }
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)board {
    return NSPasteboardReadingAsKeyedArchive;
}
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)board { return @[ kTrackType ]; }
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    return [NSKeyedArchiver archivedDataWithRootObject:self];
}
@end

static PBTrack *track(NSInteger number) {
    PBTrack *t = [[PBTrack alloc] init];
    t->number = number;
    return t;
}

/* A class which saves its items as one blob, and decodes it as "an array" */
@interface PBBlob : NSObject <NSPasteboardReading, NSPasteboardWriting, NSSecureCoding> {
@public
    NSArray *blob;
}
@end

@implementation PBBlob
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) blob = [coder decodeObjectOfClass:NSArray.class forKey:@"Blob"];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:blob forKey:@"Blob"]; }
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)board { return @[ kBlobType ]; }
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)board {
    return NSPasteboardReadingAsKeyedArchive;
}
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)board { return @[ kBlobType ]; }
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    return [NSKeyedArchiver archivedDataWithRootObject:self];
}
@end

/* Objects and files together: all the items come back, each by the class that asks for it */
static void test_pasteboard_objects_and_files(void) {
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard pasteboardWithName:@"test.pasteboard.objects"];
    NSInteger before = board.changeCount;
    [board clearContents];
    ASSERT_TRUE(board.changeCount > before);

    NSURL *file = [NSURL fileURLWithPath:@"/tmp/no such folder/a b.mp3"];
    NSArray *objects = @[ track(7), file, track(8) ];
    ASSERT_TRUE([board writeObjects:objects]);
    ASSERT_EQ(board.pasteboardItems.count, 3);

    NSArray<PBTrack *> *tracks = [board readObjectsForClasses:@[ PBTrack.class ] options:@{}];
    ASSERT_EQ(tracks.count, 2);
    ASSERT_EQ(tracks[0]->number, 7);
    ASSERT_EQ(tracks[1]->number, 8);
    NSArray<NSURL *> *urls = [board readObjectsForClasses:@[ NSURL.class ] options:@{}];
    ASSERT_EQ(urls.count, 1);
    ASSERT_STR_EQ(urls[0].path.UTF8String, file.path.UTF8String);

    ASSERT_TRUE([board.types containsObject:kTrackType]);
    ASSERT_TRUE([board.types containsObject:NSPasteboardTypeFileURL]);
    ASSERT_TRUE([board.types containsObject:NSFilenamesPboardType]);
    NSArray<NSString *> *paths = [board propertyListForType:NSFilenamesPboardType];
    ASSERT_EQ(paths.count, 1);
    ASSERT_STR_EQ(paths[0].UTF8String, file.path.UTF8String);
    ASSERT_TRUE([board canReadItemWithDataConformingToTypes:@[ kTrackType ]]);
    ASSERT_TRUE([board canReadItemWithDataConformingToTypes:@[ NSPasteboardTypeFileURL ]]);
    ASSERT_TRUE(![board canReadItemWithDataConformingToTypes:@[ @"test.pasteboard.nothing" ]]);

    /* a new content replaces all of it */
    [board clearContents];
    ASSERT_EQ([board readObjectsForClasses:@[ PBTrack.class ] options:@{}].count, 0);
    ASSERT_TRUE(![board canReadItemWithDataConformingToTypes:@[ kTrackType ]]);
}

/* The class which decodes its blob as an array reads what the same class wrote */
static void test_pasteboard_blob_class(void) {
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard pasteboardWithName:@"test.pasteboard.blob"];
    [board clearContents];
    PBBlob *blob = [[PBBlob alloc] init];
    blob->blob = @[ @"Artists", @"Albums" ];
    ASSERT_TRUE([board writeObjects:@[ blob ]]);
    ASSERT_TRUE([board.types containsObject:kBlobType]);
    NSArray<PBBlob *> *read = [board readObjectsForClasses:@[ PBBlob.class ] options:@{}];
    ASSERT_EQ(read.count, 1);
    ASSERT_EQ(read[0]->blob.count, 2);
    ASSERT_STR_EQ([read[0]->blob[1] UTF8String], "Albums");
    /* and nothing of another class */
    ASSERT_EQ([board readObjectsForClasses:@[ PBTrack.class ] options:@{}].count, 0);
}

/* A private pasteboard is a pasteboard of its own: the general one does not see it, and it keeps its own changes */
static void test_pasteboard_private_is_apart(void) {
    [NSApplication sharedApplication];
    NSPasteboard *general = [NSPasteboard generalPasteboard];
    [general clearContents];
    [general setString:@"general" forType:NSPasteboardTypeString];
    NSPasteboard *board = [NSPasteboard pasteboardWithName:@"test.pasteboard.private"];
    ASSERT_TRUE(board == [NSPasteboard pasteboardWithName:@"test.pasteboard.private"]);
    ASSERT_TRUE(board != general);
    ASSERT_STR_EQ(board.name.UTF8String, "test.pasteboard.private");
    NSInteger generalCount = general.changeCount;
    [board clearContents];
    [board writeObjects:@[ @"private" ]];
    ASSERT_EQ(general.changeCount, generalCount);
    ASSERT_STR_EQ([[board readObjectsForClasses:@[ NSString.class ] options:@{}].firstObject UTF8String], "private");
    ASSERT_STR_EQ([general stringForType:NSPasteboardTypeString].UTF8String, "general");
}

/* The text of the general pasteboard: set and read back, new lines kept, and every change counted */
static void test_pasteboard_general_text(void) {
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    NSInteger before = board.changeCount;
    ASSERT_TRUE([board setString:@"one\ntwo \u00e9\U0001F600" forType:NSPasteboardTypeString]);
    ASSERT_STR_EQ([board stringForType:NSPasteboardTypeString].UTF8String, "one\ntwo \u00e9\U0001F600");
    [board clearContents];
    ASSERT_TRUE(board.changeCount > before);
    ASSERT_TRUE([board stringForType:NSPasteboardTypeString] == nil);
    [board setString:@"again" forType:NSPasteboardTypeString];
    NSArray<NSString *> *strings = [board readObjectsForClasses:@[ NSString.class ] options:@{}];
    ASSERT_EQ(strings.count, 1);
    ASSERT_STR_EQ(strings[0].UTF8String, "again");
#ifndef _WIN32
    /* the system's clipboard gets the text (the other programs read it there) */
    ASSERT_TRUE(_cr_gtk_clipboard_has_text());
#endif
}

#ifndef _WIN32

/* --- The general pasteboard on the system's clipboard of GTK: what other programs see, and what they put there --- */

static void pump_a_while(double seconds) {
    gint64 end = g_get_monotonic_time() + (gint64)(seconds * G_USEC_PER_SEC);
    while (g_get_monotonic_time() < end) {
        if (!g_main_context_iteration(NULL, FALSE)) g_usleep(1000);
    }
}

static BOOL pump_until_true(BOOL (^condition)(void)) {
    gint64 end = g_get_monotonic_time() + 5 * G_USEC_PER_SEC;
    while (g_get_monotonic_time() < end) {
        if (condition()) return YES;
        if (!g_main_context_iteration(NULL, FALSE)) g_usleep(1000);
    }
    return condition();
}

#if CR_GTK == 3

static NSDictionary<NSString *, NSData *> *g_foreign = nil; /* what clipboard_set_foreign has put there */

static void foreign_get(GtkClipboard *clip, GtkSelectionData *selection, guint info, gpointer data) {
    (void)clip; (void)data; (void)info;
    gchar *name = gdk_atom_name(gtk_selection_data_get_target(selection));
    NSData *bytes = name ? g_foreign[[NSString stringWithUTF8String:name]] : nil;
    g_free(name);
    if (bytes) gtk_selection_data_set(selection, gtk_selection_data_get_target(selection), 8, bytes.bytes, (gint)bytes.length);
}

static void foreign_clear(GtkClipboard *clip, gpointer data) { (void)clip; (void)data; }

/* Another program puts these formats on the clipboard (here: the clipboard is set with no help of the pasteboard) */
static void clipboard_set_foreign(NSDictionary<NSString *, NSData *> *formats) {
    GtkClipboard *clip = gtk_clipboard_get_default(gdk_display_get_default());
    g_foreign = formats;
    GtkTargetEntry *table = g_new0(GtkTargetEntry, formats.count);
    guint i = 0;
    for (NSString *mime in formats) {
        table[i].target = g_strdup(mime.UTF8String);
        table[i].info = i;
        i++;
    }
    gtk_clipboard_set_with_data(clip, table, i, foreign_get, foreign_clear, NULL);
    for (guint k = 0; k < i; k++) g_free(table[k].target);
    g_free(table);
}

static void clipboard_clear_foreign(void) {
    gtk_clipboard_clear(gtk_clipboard_get_default(gdk_display_get_default()));
}

/* What a program reading the clipboard gets for a format: nil if it is not offered */
static NSData *clipboard_read(const char *mime) {
    GtkClipboard *clip = gtk_clipboard_get_default(gdk_display_get_default());
    GtkSelectionData *selection = gtk_clipboard_wait_for_contents(clip, gdk_atom_intern(mime, FALSE));
    if (!selection) return nil;
    gint length = gtk_selection_data_get_length(selection);
    NSData *data = length >= 0 ? [NSData dataWithBytes:gtk_selection_data_get_data(selection) length:(NSUInteger)length] : nil;
    gtk_selection_data_free(selection);
    return data;
}

#else

static GdkContentProvider *g_foreign = NULL;

static void clipboard_set_foreign(NSDictionary<NSString *, NSData *> *formats) {
    GdkClipboard *clip = gdk_display_get_clipboard(gdk_display_get_default());
    GdkContentProvider *providers[8];
    int n = 0;
    for (NSString *mime in formats) {
        GBytes *bytes = g_bytes_new(formats[mime].bytes, formats[mime].length);
        providers[n++] = gdk_content_provider_new_for_bytes(mime.UTF8String, bytes);
        g_bytes_unref(bytes);
    }
    if (g_foreign) g_object_unref(g_foreign);
    g_foreign = gdk_content_provider_new_union(providers, (gsize)n);
    gdk_clipboard_set_content(clip, g_foreign);
}

static void clipboard_clear_foreign(void) {
    gdk_clipboard_set_content(gdk_display_get_clipboard(gdk_display_get_default()), NULL);
}

typedef struct {
    BOOL done;
    GInputStream *stream;
    GOutputStream *memory;
} TestRead;

static void test_read_done(GObject *source, GAsyncResult *result, gpointer data) {
    TestRead *r = data;
    r->stream = gdk_clipboard_read_finish(GDK_CLIPBOARD(source), result, NULL, NULL);
    r->done = YES;
}

static void test_splice_done(GObject *source, GAsyncResult *result, gpointer data) {
    TestRead *r = data;
    g_output_stream_splice_finish(G_OUTPUT_STREAM(source), result, NULL);
    r->done = YES;
}

static NSData *clipboard_read(const char *mime) {
    GdkClipboard *clip = gdk_display_get_clipboard(gdk_display_get_default());
    if (!gdk_content_formats_contain_mime_type(gdk_clipboard_get_formats(clip), mime)) return nil;
    const char *mimes[] = { mime, NULL };
    TestRead state = { NO, NULL, NULL };
    TestRead *r = &state; /* (blocks copy what they capture) */
    gdk_clipboard_read_async(clip, mimes, G_PRIORITY_DEFAULT, NULL, test_read_done, r);
    if (!pump_until_true(^BOOL { return r->done; }) || !r->stream) return nil;
    r->done = NO;
    r->memory = g_memory_output_stream_new_resizable();
    g_output_stream_splice_async(r->memory, r->stream,
                                 G_OUTPUT_STREAM_SPLICE_CLOSE_SOURCE | G_OUTPUT_STREAM_SPLICE_CLOSE_TARGET,
                                 G_PRIORITY_DEFAULT, NULL, test_splice_done, r);
    if (!pump_until_true(^BOOL { return r->done; })) return nil;
    GBytes *bytes = g_memory_output_stream_steal_as_bytes(G_MEMORY_OUTPUT_STREAM(r->memory));
    NSData *data = [NSData dataWithBytes:g_bytes_get_data(bytes, NULL) length:g_bytes_get_size(bytes)];
    g_bytes_unref(bytes);
    g_object_unref(r->memory);
    g_object_unref(r->stream);
    return data;
}

#endif

static NSString *clipboard_string(const char *mime) {
    NSData *data = clipboard_read(mime);
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

/* The files of the pasteboard go out as what file managers read: text/uri-list, x-special/gnome-copied-files and
   the kde mark, the paths as text, and the private format for the programs of this library */
static void test_pasteboard_clipboard_files_out(void) {
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    NSURL *a = [NSURL fileURLWithPath:@"/tmp/no such folder/a b.mp3"];
    NSURL *b = [NSURL fileURLWithPath:@"/tmp/no such folder/\u00e9t\u00e9 #1.flac"];
    NSInteger before = board.changeCount;
    NSArray *objects = @[ a, b, track(5) ];
    ASSERT_TRUE([board writeObjects:objects]);
    ASSERT_TRUE(board.changeCount >= before);

    NSString *uris = clipboard_string("text/uri-list");
    ASSERT_TRUE(uris != nil);
    NSArray<NSString *> *lines = [uris componentsSeparatedByString:@"\r\n"];
    ASSERT_EQ(lines.count, 3); /* two and the end of the last */
    ASSERT_STR_EQ(lines[0].UTF8String, "file:///tmp/no%20such%20folder/a%20b.mp3");
    ASSERT_STR_EQ([NSURL URLWithString:lines[1]].path.UTF8String, b.path.UTF8String);
    ASSERT_TRUE([lines[1] rangeOfString:@" "].location == NSNotFound); /* percent-encoded */
    ASSERT_TRUE([lines[1] rangeOfString:@"#"].location == NSNotFound);
    ASSERT_STR_EQ(lines[2].UTF8String, "");

    NSString *gnome = clipboard_string("x-special/gnome-copied-files");
    NSArray<NSString *> *gl = [gnome componentsSeparatedByString:@"\n"];
    ASSERT_EQ(gl.count, 3);
    ASSERT_STR_EQ(gl[0].UTF8String, "copy");
    ASSERT_STR_EQ(gl[1].UTF8String, lines[0].UTF8String);
    ASSERT_STR_EQ(gl[2].UTF8String, lines[1].UTF8String);
    ASSERT_STR_EQ(clipboard_string("application/x-kde-cutselection").UTF8String, "0");
    ASSERT_TRUE(clipboard_read("application/x-apekitten-pasteboard") != nil);

    /* the paths as text (the track has none) */
    ASSERT_TRUE(_cr_gtk_clipboard_has_text());

    /* the data is served after the writing code has returned and the loop has run */
    pump_a_while(0.2);
    ASSERT_STR_EQ(clipboard_string("text/uri-list").UTF8String, uris.UTF8String);

    /* a pasteboard of a drag stays in the process */
    NSPasteboard *drag = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [drag clearContents];
    [drag writeObjects:@[ [NSURL fileURLWithPath:@"/tmp/dragged only.mp3"] ]];
    ASSERT_STR_EQ(clipboard_string("text/uri-list").UTF8String, uris.UTF8String);
    ASSERT_EQ([drag readObjectsForClasses:@[ NSURL.class ] options:@{}].count, 1);

    /* and clearing empties the clipboard for the others (when the main loop has run, so that "clear, then write" is
       not two changes of the clipboard) */
    [board clearContents];
    pump_a_while(0.2);
    ASSERT_TRUE(clipboard_read("text/uri-list") == nil);
    ASSERT_TRUE(clipboard_read("application/x-apekitten-pasteboard") == nil);
}

/* Text goes out with the files' paths when there is no text, and own text stays text */
static void test_pasteboard_clipboard_text_and_paths(void) {
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    [board writeObjects:@[ [NSURL fileURLWithPath:@"/tmp/p one.mp3"], [NSURL fileURLWithPath:@"/tmp/p two.mp3"] ]];
    ASSERT_TRUE(_cr_gtk_clipboard_has_text());
    /* (GTK 3 writes the new lines of text targets as CR LF) */
    NSString *paths = [clipboard_string("text/plain;charset=utf-8") stringByReplacingOccurrencesOfString:@"\r\n"
                                                                                              withString:@"\n"];
    ASSERT_STR_EQ(paths.UTF8String, "/tmp/p one.mp3\n/tmp/p two.mp3");
    [board clearContents];
    [board setString:@"just text" forType:NSPasteboardTypeString];
    ASSERT_STR_EQ(clipboard_string("text/plain;charset=utf-8").UTF8String, "just text");
    ASSERT_TRUE(clipboard_read("text/uri-list") == nil);
    [board clearContents];
}

/* What another program puts on the clipboard is what the pasteboard has: file lists of text/uri-list and of
   gnome-copied-files (a cut is a copy here), and text */
static void test_pasteboard_clipboard_foreign_files(void) {
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    NSInteger before = board.changeCount;

    clipboard_set_foreign(@{ @"text/uri-list": [@"# a comment\r\nfile:///tmp/no%20such/a%20b.mp3\r\n\r\n"
                                                 "file:///tmp/no%20such/%C3%A9.mp3\r\nhttp://example.com/x\r\n"
                                                    dataUsingEncoding:NSUTF8StringEncoding] });
    ASSERT_TRUE(pump_until_true(^BOOL { return board.changeCount != before; }));
    NSArray<NSURL *> *urls = [board readObjectsForClasses:@[ NSURL.class ] options:@{}];
    ASSERT_EQ(urls.count, 2);
    ASSERT_STR_EQ(urls[0].path.UTF8String, "/tmp/no such/a b.mp3");
    ASSERT_STR_EQ(urls[1].path.UTF8String, "/tmp/no such/\u00e9.mp3");
    ASSERT_TRUE([board canReadItemWithDataConformingToTypes:@[ NSPasteboardTypeFileURL ]]);
    ASSERT_TRUE([board.types containsObject:NSPasteboardTypeFileURL]);
    ASSERT_EQ(board.pasteboardItems.count, 2);
    NSArray<NSString *> *paths = [board propertyListForType:NSFilenamesPboardType];
    ASSERT_EQ(paths.count, 2);

    /* gnome-copied-files, cut */
    before = board.changeCount;
    clipboard_set_foreign(@{ @"x-special/gnome-copied-files": [@"cut\nfile:///tmp/x%20y/one.mp3\nfile:///tmp/x%20y/two.mp3"
                                                                  dataUsingEncoding:NSUTF8StringEncoding] });
    ASSERT_TRUE(pump_until_true(^BOOL { return board.changeCount != before; }));
    urls = [board readObjectsForClasses:@[ NSURL.class ] options:@{}];
    ASSERT_EQ(urls.count, 2);
    ASSERT_STR_EQ(urls[1].path.UTF8String, "/tmp/x y/two.mp3");

    /* the same pasteboard offers them on to others again, as a copy */
    [board clearContents];
    ASSERT_TRUE([board writeObjects:urls]);
    ASSERT_TRUE([clipboard_string("x-special/gnome-copied-files") hasPrefix:@"copy\nfile:///tmp/x%20y/one.mp3"]);

    /* the paths of other programs' text only */
    before = board.changeCount;
    clipboard_set_foreign(@{ @"text/plain;charset=utf-8": [@"plain \u00e9 text" dataUsingEncoding:NSUTF8StringEncoding],
                             @"UTF8_STRING": [@"plain \u00e9 text" dataUsingEncoding:NSUTF8StringEncoding] });
    ASSERT_TRUE(pump_until_true(^BOOL { return board.changeCount != before; }));
    ASSERT_STR_EQ([board stringForType:NSPasteboardTypeString].UTF8String, "plain \u00e9 text");
    ASSERT_EQ([board readObjectsForClasses:@[ NSURL.class ] options:@{}].count, 0);

    /* and nothing at all */
    clipboard_clear_foreign();
    pump_a_while(0.3);
    [board clearContents];
}

/* The program's own objects survive a trip through the private format, as another process of the program would send
   them: the format alone is set on the clipboard by "another program" */
static void test_pasteboard_clipboard_own_objects(void) {
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    NSURL *file = [NSURL fileURLWithPath:@"/tmp/no such folder/own.mp3"];
    NSArray *objects = @[ track(11), file, track(12) ];
    ASSERT_TRUE([board writeObjects:objects]);
    NSData *blob = clipboard_read("application/x-apekitten-pasteboard");
    ASSERT_TRUE(blob.length > 8);
    ASSERT_TRUE(memcmp(blob.bytes, "CRPB", 4) == 0);

    [board clearContents];
    ASSERT_EQ([board readObjectsForClasses:@[ PBTrack.class ] options:@{}].count, 0);
    NSInteger before = board.changeCount;
    clipboard_set_foreign(@{ @"application/x-apekitten-pasteboard": blob });
    ASSERT_TRUE(pump_until_true(^BOOL { return board.changeCount != before; }));
    NSArray<PBTrack *> *tracks = [board readObjectsForClasses:@[ PBTrack.class ] options:@{}];
    ASSERT_EQ(tracks.count, 2);
    ASSERT_EQ(tracks[0]->number, 11);
    ASSERT_EQ(tracks[1]->number, 12);
    NSArray<NSURL *> *urls = [board readObjectsForClasses:@[ NSURL.class ] options:@{}];
    ASSERT_EQ(urls.count, 1);
    ASSERT_STR_EQ(urls[0].path.UTF8String, file.path.UTF8String);
    ASSERT_EQ(board.pasteboardItems.count, 3);

    /* a damaged blob is not taken */
    before = board.changeCount;
    clipboard_set_foreign(@{ @"application/x-apekitten-pasteboard": [NSData dataWithBytes:blob.bytes length:blob.length - 3] });
    ASSERT_TRUE(pump_until_true(^BOOL { return board.changeCount != before; }));
    ASSERT_EQ([board readObjectsForClasses:@[ PBTrack.class ] options:@{}].count, 0);
    clipboard_clear_foreign();
    pump_a_while(0.2);
    [board clearContents];
}

/* The two halves of a run with two processes (a script sets the variables; otherwise they do nothing): this process
   writes files and an object and serves the clipboard for CR_TEST_CLIPBOARD_HOLD seconds while another program reads
   it, and this process reads what another program (xclip) has put on the clipboard, a list of two files. */
static void test_pasteboard_clipboard_two_process_write(void) {
    const char *hold = getenv("CR_TEST_CLIPBOARD_HOLD");
    if (!hold) return;
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    NSArray *objects = @[ [NSURL fileURLWithPath:@"/tmp/two process/a b.mp3"],
                          [NSURL fileURLWithPath:@"/tmp/two process/\u00e9t\u00e9.flac"], track(42) ];
    ASSERT_TRUE([board writeObjects:objects]);
    fprintf(stderr, "clipboard written\n");
    pump_a_while(atof(hold));
}

static void test_pasteboard_clipboard_two_process_read(void) {
    if (!getenv("CR_TEST_CLIPBOARD_EXPECT")) return;
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    NSArray<NSURL *> *urls = nil;
    for (int i = 0; i < 50 && urls.count != 2; i++) {
        pump_a_while(0.1);
        urls = [board readObjectsForClasses:@[ NSURL.class ] options:@{}];
    }
    ASSERT_EQ(urls.count, 2);
    ASSERT_STR_EQ(urls[0].path.UTF8String, "/tmp/two process/a b.mp3");
    ASSERT_STR_EQ(urls[1].path.UTF8String, "/tmp/two process/\u00e9t\u00e9.flac");
    fprintf(stderr, "clipboard read: %s, %s\n", urls[0].path.UTF8String, urls[1].path.UTF8String);
}

#endif

void run_pasteboard_tests(void) {
    RUN_TEST(test_pasteboard_objects_and_files);
    RUN_TEST(test_pasteboard_blob_class);
    RUN_TEST(test_pasteboard_private_is_apart);
    RUN_TEST(test_pasteboard_general_text);
#ifndef _WIN32
    RUN_TEST(test_pasteboard_clipboard_files_out);
    RUN_TEST(test_pasteboard_clipboard_text_and_paths);
    RUN_TEST(test_pasteboard_clipboard_foreign_files);
    RUN_TEST(test_pasteboard_clipboard_own_objects);
    RUN_TEST(test_pasteboard_clipboard_two_process_write);
    RUN_TEST(test_pasteboard_clipboard_two_process_read);
#endif
}
