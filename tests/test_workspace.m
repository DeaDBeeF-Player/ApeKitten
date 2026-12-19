/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * -[NSWorkspace activateFileViewerSelectingURLs:] ("Show in File Manager"). Suite "workspace" (--suite=workspace).
 *
 * The program asks the file manager over D-Bus (org.freedesktop.FileManager1.ShowItems) to show all the items, and
 * when that fails it opens the folder of the first item with the default handler. Both the D-Bus call and the opening
 * are injected into _CRWorkspaceShowItems, so these tests need neither a session bus nor a file manager: they check
 * the URI list the call gets (all the files, escaped) and the fallback (a failing call, a reply which comes later, a
 * folder, a URL which is not a file).
 *
 * The production call (_CRWorkspaceDBusShowItems) needs a session bus: test_production_call_reaches_the_session_bus
 * runs only when APEKITTEN_TEST_SESSION_BUS is set in the environment (for example under dbus-run-session, with
 * dbus-monitor to see the call); otherwise it is skipped. Nothing else of these tests talks to a bus.
 */
#import <Cocoa/Cocoa.h>
#include <glib/gstdio.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void ws_pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
}

/* What a run of _CRWorkspaceShowItems did */
@interface WSRecord : NSObject
@property (nonatomic) NSInteger calls;
@property (nonatomic, copy) NSArray<NSString *> *uris;
@property (nonatomic, copy) void (^pendingReply)(BOOL ok);
@property (nonatomic) NSMutableArray<NSString *> *opened;
@end
@implementation WSRecord
- (instancetype)init {
    if ((self = [super init])) _opened = [NSMutableArray array];
    return self;
}
@end

/* answer: 1 the call works, 0 it fails at once, -1 it answers later (the reply is kept in the record) */
static WSRecord *ws_run(NSArray<NSURL *> *urls, int answer) {
    WSRecord *rec = [[WSRecord alloc] init];
    _CRWorkspaceShowItems(urls, ^(NSArray<NSString *> *uris, void (^reply)(BOOL ok)) {
        rec.calls++;
        rec.uris = uris;
        if (answer < 0) rec.pendingReply = reply;
        else reply(answer > 0);
    }, ^(NSString *uri) {
        [rec.opened addObject:uri];
    });
    return rec;
}

static void test_all_the_files_go_to_the_file_manager_escaped(void) {
    NSArray<NSURL *> *urls = @[
        [NSURL fileURLWithPath:@"/tmp/ws test/a b.mp3"],
        [NSURL fileURLWithPath:@"/tmp/ws test/café 日本.flac"],
        [NSURL fileURLWithPath:@"/music/100% #1 [live] & more.ogg"],
        [NSURL fileURLWithPath:@"/plain/x.wav"],
    ];
    WSRecord *rec = ws_run(urls, 1);
    ASSERT_EQ(rec.calls, 1);
    ASSERT_EQ(rec.uris.count, 4);
    ASSERT_STR_EQ(rec.uris[0].UTF8String, "file:///tmp/ws%20test/a%20b.mp3");
    ASSERT_STR_EQ(rec.uris[1].UTF8String, "file:///tmp/ws%20test/caf%C3%A9%20%E6%97%A5%E6%9C%AC.flac");
    ASSERT_STR_EQ(rec.uris[2].UTF8String, "file:///music/100%25%20%231%20%5Blive%5D%20&%20more.ogg");
    ASSERT_STR_EQ(rec.uris[3].UTF8String, "file:///plain/x.wav");
    /* the file manager did it: no fallback */
    ASSERT_EQ(rec.opened.count, 0);
}

static void test_a_failing_call_opens_the_parent_folder_of_the_first_item(void) {
    NSArray<NSURL *> *urls = @[
        [NSURL fileURLWithPath:@"/tmp/ws dir/café/a b.mp3"],
        [NSURL fileURLWithPath:@"/elsewhere/b.mp3"],
    ];
    WSRecord *rec = ws_run(urls, 0);
    ASSERT_EQ(rec.calls, 1);
    ASSERT_EQ(rec.uris.count, 2);
    ASSERT_EQ(rec.opened.count, 1);
    /* the folder, never the file */
    ASSERT_STR_EQ(rec.opened[0].UTF8String, "file:///tmp/ws%20dir/caf%C3%A9");
}

static void test_a_folder_is_opened_itself_when_the_call_fails(void) {
    char *tmpl = g_strdup("/tmp/ws-test-XXXXXX");
    char *dir = g_mkdtemp(tmpl);
    ASSERT_TRUE(dir != NULL);
    char *sub = g_build_filename(dir, "my folder", NULL);
    ASSERT_EQ(g_mkdir(sub, 0755), 0);
    NSString *subPath = @(sub);
    WSRecord *rec = ws_run(@[ [NSURL fileURLWithPath:subPath isDirectory:YES] ], 0);
    char *expected = g_filename_to_uri(sub, NULL, NULL);
    g_rmdir(sub);
    g_rmdir(dir);
    ASSERT_EQ(rec.opened.count, 1);
    ASSERT_STR_EQ(rec.opened[0].UTF8String, expected);
    ASSERT_TRUE(strstr(expected, "my%20folder") != NULL);
    g_free(expected);
    g_free(sub);
    g_free(tmpl);
}

static void test_the_fallback_waits_for_the_reply(void) {
    WSRecord *rec = ws_run(@[ [NSURL fileURLWithPath:@"/tmp/ws late/x.mp3"] ], -1);
    ASSERT_EQ(rec.calls, 1);
    ws_pump(5);
    ASSERT_EQ(rec.opened.count, 0); /* the call is still out: nothing is opened yet */
    rec.pendingReply(NO);           /* the timeout or the error comes */
    ASSERT_EQ(rec.opened.count, 1);
    ASSERT_STR_EQ(rec.opened[0].UTF8String, "file:///tmp/ws%20late");

    WSRecord *ok = ws_run(@[ [NSURL fileURLWithPath:@"/tmp/ws late/x.mp3"] ], -1);
    ok.pendingReply(YES);
    ASSERT_EQ(ok.opened.count, 0);
}

static void test_urls_which_are_not_files_are_not_sent_to_the_file_manager(void) {
    WSRecord *rec = ws_run(@[ [NSURL URLWithString:@"https://example.com/a%20b"] ], 1);
    ASSERT_EQ(rec.calls, 0);
    ASSERT_EQ(rec.opened.count, 1);
    ASSERT_STR_EQ(rec.opened[0].UTF8String, "https://example.com/a%20b");

    /* mixed: only the file goes to the file manager */
    WSRecord *mixed = ws_run(@[ [NSURL URLWithString:@"https://example.com/"], [NSURL fileURLWithPath:@"/tmp/m.mp3"] ], 1);
    ASSERT_EQ(mixed.calls, 1);
    ASSERT_EQ(mixed.uris.count, 1);
    ASSERT_STR_EQ(mixed.uris[0].UTF8String, "file:///tmp/m.mp3");
    ASSERT_EQ(mixed.opened.count, 0);
}

static void test_nothing_happens_without_urls(void) {
    WSRecord *rec = ws_run(@[], 0);
    ASSERT_EQ(rec.calls, 0);
    ASSERT_EQ(rec.opened.count, 0);
    WSRecord *none = ws_run(nil, 0);
    ASSERT_EQ(none.calls, 0);
    ASSERT_EQ(none.opened.count, 0);
}

/* The real call: needs a session bus. Whatever the file manager does, the reply comes (the 2 second timeout at the
   latest), and a bus without a file manager gives NO. */
static void test_production_call_reaches_the_session_bus(void) {
    if (!getenv("APEKITTEN_TEST_SESSION_BUS")) {
        SKIP_TEST("no session bus requested (APEKITTEN_TEST_SESSION_BUS)");
    }
    __block int answer = -1;
    _CRWorkspaceDBusShowItems(@[ @"file:///nonexistent-apekitten-test/a%20b.mp3" ], ^(BOOL ok) {
        answer = ok ? 1 : 0;
    });
    for (int i = 0; i < 1500 && answer < 0; i++) ws_pump(1);
    ASSERT_TRUE(answer >= 0);
    fprintf(stderr, "  (session bus reply: %s)\n", answer ? "the file manager answered" : "failed, as without a file manager");
}

void run_workspace_tests(void) {
    RUN_TEST(test_all_the_files_go_to_the_file_manager_escaped);
    RUN_TEST(test_a_failing_call_opens_the_parent_folder_of_the_first_item);
    RUN_TEST(test_a_folder_is_opened_itself_when_the_call_fails);
    RUN_TEST(test_the_fallback_waits_for_the_reply);
    RUN_TEST(test_urls_which_are_not_files_are_not_sent_to_the_file_manager);
    RUN_TEST(test_nothing_happens_without_urls);
    RUN_TEST(test_production_call_reaches_the_session_bus);
}
