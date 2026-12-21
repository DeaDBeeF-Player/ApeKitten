/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * -[NSWorkspace recycleURLs:completionHandler:]. Suite "recycle" (--suite=recycle), run by both test programs.
 *
 * No test trashes anything: the test programs link mocks in the place of the system calls (gtk/CRTrashSystem.m,
 * win32/CRShellTrashSystem.cpp), so the real ones are not in them. The paths do not exist. What is tested is what the
 * code asks of the system and what it makes of the answers; that the system then moves the item to its trash is
 * assumed.
 */
#import <Cocoa/Cocoa.h>
#ifdef _WIN32
#include "trash_mock.h"
extern void _CRDispatchBridgeInstall(void);
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#import <AppKit/gtk/_cr_gtk.h>
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#include <errno.h>
#include <sys/stat.h>
#include <unistd.h>
#endif
#include <pthread.h>
#include <stdlib.h>
#import "test_harness.h"

#ifdef _WIN32
#define NOWHERE @"C:/nonexistent-apekitten-trash"
#else
#define NOWHERE @"/nonexistent-apekitten-trash"
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(10);
#else
    while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
    g_usleep(10000);
#endif
}

#ifndef _WIN32
/* --- The mock of gtk/CRTrashSystem.m ---
   Every path under NOWHERE is a file, except those with "missing" (ENOENT) or "locked" (EACCES) in them. A test may
   give a path the identity of another one, or set the error of the trash call. */

static struct {
    BOOL armed;
    int calls;
    char *trashed;        /* the path of the last call */
    GQuark domain;        /* 0: the call works */
    int code;
    const char *trash;    /* the user's trash directory */
    const char *original; /* this path... */
    struct stat identity; /* ...is this file */
    const char *changed;  /* this one is another file every time it is asked for */
} g_system;

static void require_armed(void) {
    if (!g_system.armed) {
        fprintf(stderr, "FAIL: a test reached the trash code without arming the mock\n");
        abort();
    }
}

int _CRSystemStat(const char *path, struct stat *info) {
    require_armed();
    static ino_t other = 1000;
    memset(info, 0, sizeof(*info));
    if (g_system.original && strcmp(path, g_system.original) == 0) {
        *info = g_system.identity;
        return 0;
    }
    if (!g_str_has_prefix(path, NOWHERE.UTF8String) || strstr(path, "missing")) {
        errno = ENOENT;
        return -1;
    }
    if (strstr(path, "locked")) {
        errno = EACCES;
        return -1;
    }
    info->st_dev = 77;
    info->st_ino = g_system.changed && strcmp(path, g_system.changed) == 0 ? other++ : 5;
    return 0;
}

gboolean _CRSystemTrash(GFile *file, GError **error) {
    require_armed();
    g_system.calls++;
    g_free(g_system.trashed);
    g_system.trashed = g_file_get_path(file);
    if (!g_system.domain) return TRUE;
    g_set_error_literal(error, g_system.domain, g_system.code, "mock");
    return FALSE;
}

char *_CRSystemTrashDirectory(void) {
    require_armed();
    return g_strdup(g_system.trash ? g_system.trash : "/nonexistent-apekitten-trash/Trash");
}
#endif

/* Starts over with a system which recycles everything */
static void arm(void) {
#ifdef _WIN32
    CRShellMock mock = { 0 };
    cr_shell_mock_arm(&mock);
#else
    g_free(g_system.trashed);
    memset(&g_system, 0, sizeof(g_system));
    g_system.armed = YES;
#endif
}

static int system_calls(void) {
#ifdef _WIN32
    return cr_shell_mock_log()->deletes;
#else
    return g_system.calls;
#endif
}

/* What a call reported */
@interface RecycleResult : NSObject
@property (nonatomic) BOOL called;
@property (nonatomic) BOOL calledBeforeReturn;
@property (nonatomic) NSDictionary<NSURL *, NSURL *> *items; /* the new URLs */
@property (nonatomic) NSError *error;
@end
@implementation RecycleResult
@end

static RecycleResult *recycle(NSArray<NSURL *> *urls) {
    RecycleResult *result = [[RecycleResult alloc] init];
    [[NSWorkspace sharedWorkspace] recycleURLs:urls completionHandler:^(NSDictionary *newURLs, NSError *error) {
        result.items = newURLs;
        result.error = error;
        result.called = YES;
    }];
    result.calledBeforeReturn = result.called;
    for (int i = 0; i < 500 && !result.called; i++) pump();
    return result;
}

static NSURL *nowhere(NSString *name) {
    return [NSURL fileURLWithPath:[NSString stringWithFormat:@"%@/%@", NOWHERE, name] isDirectory:NO];
}

/* --- Both systems --- */

static void test_each_file_goes_to_the_system_once_and_the_answer_comes_later(void) {
    arm();
    RecycleResult *result = recycle(@[ nowhere(@"one.txt"), nowhere(@"two.txt") ]);
    ASSERT_TRUE(result.called);
    ASSERT_TRUE(!result.calledBeforeReturn);
    ASSERT_TRUE(result.error == nil);
    ASSERT_EQ(system_calls(), 2);
}

static void test_a_missing_file_is_reported(void) {
    arm();
#ifdef _WIN32
    CRShellMock mock = { 0 };
    mock.new_item = HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
    cr_shell_mock_arm(&mock);
    RecycleResult *result = recycle(@[ nowhere(@"missing.txt") ]);
    ASSERT_EQ(cr_shell_mock_log()->deletes, 0);
    ASSERT_EQ(result.items.count, 0);
#else
    /* and the others still go */
    RecycleResult *result = recycle(@[ nowhere(@"missing.txt"), nowhere(@"good.txt") ]);
    ASSERT_EQ(g_system.calls, 1);
    ASSERT_STR_EQ(g_system.trashed, "/nonexistent-apekitten-trash/good.txt");
#endif
    ASSERT_TRUE(result.error != nil);
    ASSERT_STR_EQ(result.error.domain.UTF8String, "NSCocoaErrorDomain");
    ASSERT_EQ(result.error.code, 4);
}

static void test_a_url_which_is_not_a_file_is_refused(void) {
    arm();
    RecycleResult *result = recycle(@[ [NSURL URLWithString:@"https://example.com/nonexistent-apekitten-trash/a"] ]);
    ASSERT_EQ(result.error.code, 262);
    ASSERT_EQ(result.items.count, 0);
    ASSERT_EQ(system_calls(), 0);
}

static void test_without_a_handler_the_system_is_still_asked(void) {
    arm();
    [[NSWorkspace sharedWorkspace] recycleURLs:@[ nowhere(@"nil.txt") ] completionHandler:nil];
    ASSERT_EQ(system_calls(), 1);
}

static void test_a_call_off_the_main_thread_is_answered_off_it(void) {
    arm();
    NSURL *url = nowhere(@"queue.txt");
    pthread_t main_thread = pthread_self();
    __block BOOL onMain = YES;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [[NSWorkspace sharedWorkspace] recycleURLs:@[ url ] completionHandler:^(NSDictionary *newURLs, NSError *error) {
            (void)newURLs;
            (void)error;
            onMain = pthread_equal(pthread_self(), main_thread) != 0;
            dispatch_semaphore_signal(done);
        }];
    });
    /* (the main thread is blocked: the answer cannot come through it) */
    ASSERT_EQ(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)), 0);
    ASSERT_TRUE(!onMain);
}

#ifdef _WIN32
/* --- The Recycle Bin --- */

static RecycleResult *recycle_with(CRShellMock mock, NSString *name) {
    cr_shell_mock_arm(&mock);
    return recycle(@[ nowhere(name) ]);
}

static void test_the_operation_is_a_recycling_of_that_one_item(void) {
    CRShellMock mock = { 0 };
    NSURL *url = nowhere(@"a #1 100% %41 café 日本.txt");
    cr_shell_mock_arm(&mock);
    RecycleResult *result = recycle(@[ url ]);
    const CRShellMockLog *log = cr_shell_mock_log();
    ASSERT_EQ(log->operations, 1);
    ASSERT_EQ(log->items, 1);
    ASSERT_EQ(log->deletes, 1);
    ASSERT_EQ(log->performed, 1);
    ASSERT_EQ(log->completed, 1);
    ASSERT_EQ(log->flags, FOF_ALLOWUNDO | FOF_NO_UI | FOF_WANTNUKEWARNING | FOF_NO_CONNECTED_ELEMENTS |
                              0x00080000u /* FOFX_RECYCLEONDELETE */ | 0x00100000u /* FOFX_EARLYFAILURE */);
    ASSERT_TRUE(wcscmp(log->path, L"C:\\nonexistent-apekitten-trash\\a #1 100% %41 caf\x00e9 \x65e5\x672c.txt") == 0);
    ASSERT_TRUE(wcscmp(log->drive_root, L"C:\\") == 0);
    ASSERT_TRUE(log->dialog_refused);
    ASSERT_TRUE(log->window_allowed);
    ASSERT_TRUE(result.error == nil);
    ASSERT_STR_EQ(result.items[url].path.UTF8String,
                  "C:/nonexistent-apekitten-trash/bin/a #1 100% %41 café 日本.txt");

    /* and dialogs are possible again afterwards */
    HWND dialog = CreateWindowExW(0, L"#32770", L"", WS_POPUP, 0, 0, 1, 1, NULL, NULL, NULL, NULL);
    ASSERT_TRUE(dialog != NULL);
    DestroyWindow(dialog);
}

static void test_a_permanent_deletion_is_vetoed(void) {
    CRShellMock mock = { 0 };
    mock.permanent = 1;
    RecycleResult *result = recycle_with(mock, @"big.bin");
    ASSERT_EQ(cr_shell_mock_log()->completed, 0);
    ASSERT_EQ(result.error.code, 3328);
    ASSERT_EQ(result.items.count, 0);
}

static void test_paths_without_a_recycle_bin_do_not_reach_the_shell(void) {
    CRShellMock mock = { 0 };
    mock.network_drive = 1;
    RecycleResult *mapped = recycle_with(mock, @"mapped.txt");
    ASSERT_EQ(mapped.error.code, 3328);
    ASSERT_EQ(cr_shell_mock_log()->operations, 0);

    NSArray<NSString *> *paths = @[
        @"//nonexistent-apekitten-host/share/a.txt",
        [NOWHERE stringByAppendingString:@"/wild*.txt"],
        [NOWHERE stringByAppendingString:@"/which?.txt"],
        [NOWHERE stringByAppendingFormat:@"/%0300d.txt", 1],
        @"C:/",
    ];
    for (NSString *path in paths) {
        mock.network_drive = 0;
        cr_shell_mock_arm(&mock);
        RecycleResult *result = recycle(@[ [NSURL fileURLWithPath:path isDirectory:NO] ]);
        ASSERT_EQ(result.error.code, 3328);
        ASSERT_EQ(result.items.count, 0);
        ASSERT_EQ(cr_shell_mock_log()->operations, 0);
    }
}

static void test_failures_of_the_shell_are_reported(void) {
    struct {
        CRShellMock mock;
        NSInteger code;
    } cases[] = {
        { { .new_operation = E_FAIL }, 512 },
        { { .new_item = HRESULT_FROM_WIN32(ERROR_PATH_NOT_FOUND) }, 4 },
        { { .delete_item = E_NOTIMPL }, 512 }, /* (wine) */
        { { .perform = E_ACCESSDENIED }, 513 },
        { { .perform = HRESULT_FROM_WIN32(ERROR_WRITE_PROTECT) }, 642 },
        { { .result = HRESULT_FROM_WIN32(ERROR_SHARING_VIOLATION) }, 513 },
        { { .result = (long)0x00270005L }, 512 }, /* skipped, although a success code */
        { { .aborted = 1 }, 512 },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        RecycleResult *result = recycle_with(cases[i].mock, @"fails.txt");
        ASSERT_EQ(result.error.code, cases[i].code);
        ASSERT_EQ(result.items.count, 0);
    }
}
#else
/* --- The freedesktop trash --- */

static void test_g_file_trash_gets_the_path_byte_for_byte(void) {
    NSString *special = @"a #1 why? 100% %41 * café 日本.txt";
    NSString *longName = [NSString stringWithFormat:@"%0400d.txt", 1];
    for (NSString *name in @[ special, longName ]) {
        arm();
        NSURL *url = nowhere(name);
        /* from the escaped form of the URL too */
        RecycleResult *result = recycle(@[ [NSURL URLWithString:url.absoluteString] ]);
        ASSERT_TRUE(result.error == nil);
        ASSERT_EQ(g_system.calls, 1);
        ASSERT_STR_EQ(g_system.trashed, url.path.UTF8String);
    }
}

static void test_failures_of_g_file_trash_are_reported(void) {
    struct {
        int code;
        NSInteger expected;
    } cases[] = {
        { G_IO_ERROR_NOT_FOUND, 4 },        { G_IO_ERROR_PERMISSION_DENIED, 513 },
        { G_IO_ERROR_READ_ONLY, 642 },      { G_IO_ERROR_NOT_SUPPORTED, 3328 }, /* no trash: network and other mounts */
        { G_IO_ERROR_FAILED, 512 },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        arm();
        g_system.domain = G_IO_ERROR;
        g_system.code = cases[i].code;
        RecycleResult *result = recycle(@[ nowhere(@"fails.txt") ]);
        ASSERT_EQ(result.error.code, cases[i].expected);
        ASSERT_EQ(result.items.count, 0);
        ASSERT_EQ(g_system.calls, 1);
    }
}

static void test_what_cannot_be_looked_at_is_not_trashed(void) {
    arm();
    ASSERT_EQ(recycle(@[ nowhere(@"locked.txt") ]).error.code, 513);
    ASSERT_EQ(g_system.calls, 0);

    /* "link/.." names another file than the text without it does: GIO would be given the wrong one */
    arm();
    g_system.changed = "/nonexistent-apekitten-trash/a.txt";
    RecycleResult *result = recycle(@[ nowhere(@"link/../a.txt") ]);
    ASSERT_EQ(result.error.code, 512);
    ASSERT_EQ(g_system.calls, 0);
}

static BOOL write_text(const char *path, const char *text) {
    return g_file_set_contents(path, text, -1, NULL);
}

/* The new URL is looked up in the trash, here one made in the scratch folder of this run */
static void test_the_new_url_is_the_entry_of_that_file_in_the_trash(void) {
    char *current = g_strdup(cr_test_scratch_dir());
    char *trash = g_build_filename(current, "recycle-fixture", NULL);
    char *files = g_build_filename(trash, "files", NULL);
    char *info = g_build_filename(trash, "info", NULL);
    g_mkdir_with_parents(files, 0700);
    g_mkdir_with_parents(info, 0700);
    char *item = g_build_filename(files, "a.2.txt", NULL);
    char *entry = g_build_filename(info, "a.2.txt.trashinfo", NULL);
    BOOL made = write_text(item, "trashed") &&
        write_text(entry, "[Trash Info]\nPath=/nonexistent-apekitten-trash/a%20%231.txt\n");

    arm();
    struct stat identity;
    int looked = lstat(item, &identity);
    g_system.trash = trash;
    g_system.original = "/nonexistent-apekitten-trash/a #1.txt";
    g_system.identity = identity;
    NSURL *url = nowhere(@"a #1.txt");
    RecycleResult *found = recycle(@[ url ]);

    /* the same file, but the entry says that it came from elsewhere */
    g_system.original = "/nonexistent-apekitten-trash/other.txt";
    RecycleResult *unknown = recycle(@[ nowhere(@"other.txt") ]);
    NSString *expected = @(item);
    unlink(entry);
    unlink(item);
    rmdir(info);
    rmdir(files);
    rmdir(trash);
    g_free(entry);
    g_free(item);
    g_free(info);
    g_free(files);
    g_free(trash);
    g_free(current);

    ASSERT_TRUE(made);
    ASSERT_EQ(looked, 0);
    ASSERT_TRUE(found.error == nil);
    ASSERT_STR_EQ(found.items[url].path.UTF8String, expected.UTF8String);
    /* trashed all the same: no error, no new URL */
    ASSERT_TRUE(unknown.error == nil);
    ASSERT_EQ(unknown.items.count, 0);
}
#endif

void run_recycle_tests(void) {
#ifdef _WIN32
    _CRDispatchBridgeInstall();
#else
    [NSApplication sharedApplication];
#endif
    RUN_TEST(test_each_file_goes_to_the_system_once_and_the_answer_comes_later);
    RUN_TEST(test_a_missing_file_is_reported);
    RUN_TEST(test_a_url_which_is_not_a_file_is_refused);
    RUN_TEST(test_without_a_handler_the_system_is_still_asked);
    RUN_TEST(test_a_call_off_the_main_thread_is_answered_off_it);
#ifdef _WIN32
    RUN_TEST(test_the_operation_is_a_recycling_of_that_one_item);
    RUN_TEST(test_a_permanent_deletion_is_vetoed);
    RUN_TEST(test_paths_without_a_recycle_bin_do_not_reach_the_shell);
    RUN_TEST(test_failures_of_the_shell_are_reported);
#else
    RUN_TEST(test_g_file_trash_gets_the_path_byte_for_byte);
    RUN_TEST(test_failures_of_g_file_trash_are_reported);
    RUN_TEST(test_what_cannot_be_looked_at_is_not_trashed);
    RUN_TEST(test_the_new_url_is_the_entry_of_that_file_in_the_trash);
#endif
}
