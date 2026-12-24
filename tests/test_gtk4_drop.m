/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Files dropped from another program on a GTK 4 view: what the drag pasteboard holds (the archived array of ALL the
 * paths as NSFilenamesPboardType, the first URL as public.file-url) and the calls the view gets (prepare, perform,
 * conclude, with a copy operation). The drop is made by emitting the "drop" signal of the view's GtkDropTarget with a
 * GdkFileList (GTK 4 tests cannot drive a drag with XTEST: a drag of GTK 4 is a grab). Suite "gtk4drop"
 * (--suite=gtk4drop); GTK 4 only, the GTK 3 drop is tested in test_appkit.m.
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

#if CR_GTK == 4
@interface DropRecorderView : NSView
@property (nonatomic, strong) NSMutableArray<NSString *> *calls;
@property (nonatomic, assign) BOOL prepareAnswer;
@property (nonatomic, assign) NSDragOperation maskSeen;
@property (nonatomic, strong) NSArray *typesSeen;
@property (nonatomic, strong) NSArray *pathsSeen;
@property (nonatomic, copy) NSString *urlSeen;
@property (nonatomic, copy) NSString *stringSeen;
@end

@implementation DropRecorderView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _calls = [NSMutableArray array];
        _prepareAnswer = YES;
    }
    return self;
}
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    (void)sender;
    [_calls addObject:@"prepare"];
    return _prepareAnswer;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    [_calls addObject:@"perform"];
    NSPasteboard *pb = sender.draggingPasteboard;
    _maskSeen = sender.draggingSourceOperationMask;
    _typesSeen = pb.types;
    _pathsSeen = [pb propertyListForType:NSFilenamesPboardType];
    _urlSeen = [pb stringForType:NSPasteboardTypeFileURL];
    _stringSeen = [pb stringForType:NSPasteboardTypeString];
    return YES;
}
- (void)concludeDragOperation:(id<NSDraggingInfo>)sender {
    (void)sender;
    [_calls addObject:@"conclude"];
}
- (void)draggingEnded:(id<NSDraggingInfo>)sender {
    (void)sender;
    [_calls addObject:@"ended"];
}
@end

/* The strings of the two arrays are the same, in the same order */
static BOOL same_strings(NSArray *a, NSArray *b) {
    if (a.count != b.count) return NO;
    for (NSUInteger i = 0; i < a.count; i++) {
        if (![a[i] isEqualToString:b[i]]) return NO;
    }
    return YES;
}

static GtkDropTarget *drop_target_of(NSView *view) {
    return (GtkDropTarget *)_cr_gtk_test_controller_of_type([view _gtkWidget], GTK_TYPE_DROP_TARGET, 0);
}

/* Emits "drop" with a list of the files (paths); the answer of the signal */
static gboolean drop_files(NSView *view, const char *const *paths, int count) {
    GFile **files = g_new0(GFile *, count);
    for (int i = 0; i < count; i++) files[i] = g_file_new_for_path(paths[i]);
    GdkFileList *list = gdk_file_list_new_from_array(files, count);
    for (int i = 0; i < count; i++) g_object_unref(files[i]);
    g_free(files);
    GValue value = G_VALUE_INIT;
    g_value_init(&value, GDK_TYPE_FILE_LIST);
    g_value_take_boxed(&value, list);
    gboolean handled = FALSE;
    g_signal_emit_by_name(drop_target_of(view), "drop", &value, 5.0, 5.0, &handled);
    g_value_unset(&value);
    return handled;
}
#endif

/* A view registered for files gets every file of a drop from another program, as AppKit gives them: the paths as the
   array NSFilenamesPboardType holds, the first URL as public.file-url, a copy operation, and prepare, perform and
   conclude in that order */
static void test_gtk4_external_file_drop_gives_all_the_files(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only (the GTK 3 drop: test_drag_and_drop_between_views)");
#else
    [NSApplication sharedApplication];
    DropRecorderView *view = [[DropRecorderView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [view registerForDraggedTypes:@[ NSFilenamesPboardType, NSPasteboardTypeFileURL ]];
    ASSERT_TRUE(drop_target_of(view) != NULL);

    const char *paths[] = { "/tmp/apekitten drop/one.mp3", "/tmp/apekitten-two.flac", "/tmp/three.wav" };
    ASSERT_TRUE(drop_files(view, paths, 3));
    NSArray *expected = @[ @"prepare", @"perform", @"conclude", @"ended" ];
    ASSERT_TRUE(same_strings(view.calls, expected));
    NSArray *want = @[ @"/tmp/apekitten drop/one.mp3", @"/tmp/apekitten-two.flac", @"/tmp/three.wav" ];
    ASSERT_TRUE(same_strings(view.pathsSeen, want));
    ASSERT_STR_EQ([view.urlSeen UTF8String], "file:///tmp/apekitten%20drop/one.mp3");
    ASSERT_TRUE([view.typesSeen containsObject:NSFilenamesPboardType]);
    ASSERT_TRUE([view.typesSeen containsObject:NSPasteboardTypeFileURL]);
    ASSERT_EQ(view.maskSeen, NSDragOperationCopy);
#endif
}

/* One file is an array of one path (not the string), and a second drop replaces the first one's data */
static void test_gtk4_external_file_drop_replaces_the_previous_data(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only");
#else
    [NSApplication sharedApplication];
    DropRecorderView *view = [[DropRecorderView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [view registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    const char *first[] = { "/tmp/a.mp3", "/tmp/b.mp3" };
    ASSERT_TRUE(drop_files(view, first, 2));
    ASSERT_EQ(view.pathsSeen.count, 2);
    const char *second[] = { "/tmp/c.mp3" };
    ASSERT_TRUE(drop_files(view, second, 1));
    ASSERT_TRUE(same_strings(view.pathsSeen, @[ @"/tmp/c.mp3" ]));
    ASSERT_TRUE([view.urlSeen isEqualToString:@"file:///tmp/c.mp3"]);
#endif
}

/* A view which refuses in prepareForDragOperation: is not asked to perform, and the drop is not accepted */
static void test_gtk4_drop_stops_when_prepare_says_no(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only");
#else
    [NSApplication sharedApplication];
    DropRecorderView *view = [[DropRecorderView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    view.prepareAnswer = NO;
    [view registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    const char *paths[] = { "/tmp/a.mp3" };
    ASSERT_TRUE(!drop_files(view, paths, 1));
    ASSERT_TRUE(same_strings(view.calls, (@[ @"prepare", @"ended" ])));
#endif
}

/* A drop of text still puts the string on the pasteboard */
static void test_gtk4_text_drop_puts_the_string_on_the_pasteboard(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only");
#else
    [NSApplication sharedApplication];
    DropRecorderView *view = [[DropRecorderView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [view registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    GValue value = G_VALUE_INIT;
    g_value_init(&value, G_TYPE_STRING);
    g_value_set_string(&value, "dropped text");
    gboolean handled = FALSE;
    g_signal_emit_by_name(drop_target_of(view), "drop", &value, 5.0, 5.0, &handled);
    g_value_unset(&value);
    ASSERT_TRUE(handled);
    ASSERT_STR_EQ([view.stringSeen UTF8String], "dropped text");
    ASSERT_TRUE(same_strings(view.calls, (@[ @"prepare", @"perform", @"conclude", @"ended" ])));
#endif
}

/* As in AppKit, a window which a modal session or a sheet of its own blocks takes no drop: its views are not asked */
static void test_gtk4_blocked_window_takes_no_drop(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only (the GTK 3 drop: test_drop_on_a_blocked_window_is_refused)");
#else
    [NSApplication sharedApplication];
    DropRecorderView *view = [[DropRecorderView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [view registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 150)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = view;
    [window makeKeyAndOrderFront:nil];
    const char *paths[] = { "/tmp/a.mp3" };
    /* a sheet of its own */
    NSWindow *sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 80, 40)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    [window beginSheet:sheet completionHandler:nil];
    gboolean withSheet = drop_files(view, paths, 1);
    NSUInteger callsWithSheet = view.calls.count;
    [window endSheet:sheet];
    /* a modal session of another window */
    NSWindow *modal = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 80, 40)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    __block gboolean inSession = TRUE;
    __block NSUInteger callsInSession = 99;
    const char *const *dropped = paths;
    dispatch_async(dispatch_get_main_queue(), ^{
        inSession = drop_files(view, dropped, 1);
        callsInSession = view.calls.count;
        [NSApp stopModal];
    });
    [NSApp runModalForWindow:modal];
    [modal close];
    /* and afterwards it takes one */
    gboolean after = drop_files(view, paths, 1);
    [window close];
    ASSERT_TRUE(!withSheet);
    ASSERT_EQ(callsWithSheet, 0);
    ASSERT_TRUE(!inSession);
    ASSERT_EQ(callsInSession, 0);
    ASSERT_TRUE(after);
    ASSERT_TRUE([view.calls containsObject:@"perform"]);
#endif
}

#if CR_GTK == 4
@interface DropAnswerView : DropRecorderView
@property (nonatomic, assign) NSDragOperation answer;
@end
@implementation DropAnswerView
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    (void)sender;
    return _answer;
}
@end

@interface DropUpdatedAnswerView : DropAnswerView
@end
@implementation DropUpdatedAnswerView
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    (void)sender;
    return self.answer;
}
@end

static GdkDragAction drag_signal(NSView *view, const char *name) {
    GdkDragAction action = (GdkDragAction)0;
    g_signal_emit_by_name(drop_target_of(view), name, 5.0, 5.0, &action);
    return action;
}
#endif

/* The last answer of the view counts: after "no operation" a drop is not performed, and without draggingUpdated: the
   answer to draggingEntered: stays while the pointer moves. Another view's refusal does not matter. */
static void test_gtk4_drop_respects_the_last_answer(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only (the GTK 3 drop: test_drop_after_a_refusal_is_not_performed)");
#else
    [NSApplication sharedApplication];
    const char *paths[] = { "/tmp/a.mp3" };
    DropAnswerView *entered = [[DropAnswerView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [entered registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    ASSERT_EQ((long long)drag_signal(entered, "enter"), 0);
    ASSERT_EQ((long long)drag_signal(entered, "motion"), 0);
    ASSERT_TRUE(!drop_files(entered, paths, 1));
    ASSERT_EQ(entered.calls.count, 0);

    DropUpdatedAnswerView *updated = [[DropUpdatedAnswerView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [updated registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    updated.answer = NSDragOperationCopy;
    ASSERT_EQ((long long)drag_signal(updated, "enter"), (long long)GDK_ACTION_COPY);
    ASSERT_EQ((long long)drag_signal(entered, "enter"), 0);
    ASSERT_TRUE(drop_files(updated, paths, 1));
    [updated.calls removeAllObjects];
    ASSERT_EQ((long long)drag_signal(updated, "enter"), (long long)GDK_ACTION_COPY);
    updated.answer = NSDragOperationNone;
    ASSERT_EQ((long long)drag_signal(updated, "motion"), 0);
    ASSERT_TRUE(!drop_files(updated, paths, 1));
    ASSERT_EQ(updated.calls.count, 0);

    /* the next drag starts anew */
    entered.answer = NSDragOperationCopy;
    ASSERT_EQ((long long)drag_signal(entered, "enter"), (long long)GDK_ACTION_COPY);
    ASSERT_EQ((long long)drag_signal(entered, "motion"), (long long)GDK_ACTION_COPY);
    ASSERT_TRUE(drop_files(entered, paths, 1));
#endif
}

#if CR_GTK == 4
@interface DropUpdatedOnlyView : DropRecorderView
@end
@implementation DropUpdatedOnlyView
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    (void)sender;
    return NSDragOperationCopy;
}
@end
#endif

/* A view with neither draggingEntered: nor draggingUpdated: takes no drag, as measured on macOS (NSView's own
   draggingEntered: answers "no operation"); one with only draggingUpdated: is asked with it at once */
static void test_gtk4_view_without_an_answer_takes_no_drag(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only (the GTK 3 drop: test_view_without_an_answer_takes_no_drag)");
#else
    [NSApplication sharedApplication];
    const char *paths[] = { "/tmp/a.mp3" };
    DropRecorderView *view = [[DropRecorderView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [view registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    ASSERT_EQ((long long)drag_signal(view, "enter"), 0);
    ASSERT_EQ((long long)drag_signal(view, "motion"), 0);
    ASSERT_TRUE(!drop_files(view, paths, 1));
    ASSERT_EQ(view.calls.count, 0);

    DropUpdatedOnlyView *updated = [[DropUpdatedOnlyView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [updated registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    ASSERT_EQ((long long)drag_signal(updated, "enter"), (long long)GDK_ACTION_COPY);
    ASSERT_TRUE(drop_files(updated, paths, 1));
#endif
}

#if CR_GTK == 4
@interface DropBox : NSBox
@end
@implementation DropBox
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    (void)sender;
    return NSDragOperationCopy;
}
@end
#endif

/* A box gets a new widget when it becomes a line or stops being one: it stays a destination */
static void test_gtk4_box_stays_a_destination_with_another_type(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only (a view of GTK 3 has no drop target of its own)");
#else
    [NSApplication sharedApplication];
    const NSBoxType types[] = { NSBoxSeparator, NSBoxCustom, NSBoxPrimary, NSBoxSeparator };
    DropBox *box = [[DropBox alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [box registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    for (int i = 0; i < 4; i++) {
        box.boxType = types[i];
        ASSERT_EQ(box.registeredDraggedTypes.count, 1);
        ASSERT_TRUE(drop_target_of(box) != NULL);
        ASSERT_EQ((long long)drag_signal(box, "enter"), (long long)GDK_ACTION_COPY);
    }
    [box unregisterDraggedTypes];
    ASSERT_TRUE(drop_target_of(box) == NULL);
    box.boxType = NSBoxCustom;
    ASSERT_TRUE(drop_target_of(box) == NULL);
#endif
}

void run_gtk4_drop_tests(void) {
    RUN_TEST(test_gtk4_box_stays_a_destination_with_another_type);
    RUN_TEST(test_gtk4_view_without_an_answer_takes_no_drag);
    RUN_TEST(test_gtk4_drop_respects_the_last_answer);
    RUN_TEST(test_gtk4_external_file_drop_gives_all_the_files);
    RUN_TEST(test_gtk4_external_file_drop_replaces_the_previous_data);
    RUN_TEST(test_gtk4_drop_stops_when_prepare_says_no);
    RUN_TEST(test_gtk4_text_drop_puts_the_string_on_the_pasteboard);
    RUN_TEST(test_gtk4_blocked_window_takes_no_drop);
}
