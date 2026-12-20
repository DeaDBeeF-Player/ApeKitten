/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSWorkspace's opening and showing, up to the Windows shell, which the test program has a stand-in for */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "test_harness.h"
#import "win32/shell_mock.h"
#undef interface

static NSString *string_of(const wchar_t *wide) {
    char utf8[4096] = "";
    WideCharToMultiByte(CP_UTF8, 0, wide, -1, utf8, sizeof(utf8), NULL, NULL);
    return [NSString stringWithUTF8String:utf8];
}

static NSString *asked(void) {
    return string_of(cr_open_mock_log());
}

/* A throwaway folder with two files, and one more file in a folder of its own inside it */
static NSString *new_folder(void) {
    WCHAR temp[MAX_PATH];
    GetTempPathW(MAX_PATH, temp);
    NSString *root = [NSString stringWithFormat:@"%@cr workspace %lu", string_of(temp),
                      (unsigned long)GetCurrentProcessId()];
    [NSFileManager.defaultManager createDirectoryAtPath:[root stringByAppendingString:@"\\sub"]
                            withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *name in @[ @"\\a.txt", @"\\b.txt", @"\\sub\\c.txt" ]) {
        WCHAR *path = _cr_win32_wstring([root stringByAppendingString:name]);
        CloseHandle(CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL));
        free(path);
    }
    return root;
}

static void test_workspace_open_url(void) {
    NSString *folder = new_folder();
    NSString *file = [folder stringByAppendingString:@"\\a.txt"];
    cr_open_mock_reset();
    ASSERT_TRUE([NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://example.org/a?b=1"]]);
    ASSERT_STR_EQ(asked().UTF8String, "open https://example.org/a?b=1\n");

    cr_open_mock_reset();
    ASSERT_TRUE([NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:file]]);
    NSString *opened = [NSString stringWithFormat:@"open %@\n", file];
    ASSERT_STR_EQ(asked().UTF8String, opened.UTF8String);

    /* a file which is not there, and one the system cannot open */
    cr_open_mock_reset();
    NSString *missing = [folder stringByAppendingString:@"\\missing"];
    ASSERT_TRUE(![NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:missing]]);
    ASSERT_STR_EQ(asked().UTF8String, "");
    cr_open_mock_set_result(1155);
    ASSERT_TRUE(![NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:file]]);
    [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
}

static void test_workspace_show_items(void) {
    NSString *folder = new_folder();
    cr_open_mock_reset();
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[
        [NSURL fileURLWithPath:[folder stringByAppendingString:@"\\a.txt"]],
        [NSURL fileURLWithPath:[folder stringByAppendingString:@"\\sub\\c.txt"]],
        [NSURL fileURLWithPath:[folder stringByAppendingString:@"\\missing"]],
        [NSURL fileURLWithPath:[folder stringByAppendingString:@"\\b.txt"]],
        [NSURL URLWithString:@"https://example.org/"],
    ]];
    NSString *expected = [NSString stringWithFormat:@"select %@ %@%@|%@%@\nselect %@%@ %@%@\n", folder, folder,
                          @"\\a.txt", folder, @"\\b.txt", folder, @"\\sub", folder, @"\\sub\\c.txt"];
    ASSERT_STR_EQ(asked().UTF8String, expected.UTF8String);

    /* a URL which is not a file is opened when there is no file */
    cr_open_mock_reset();
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ [NSURL URLWithString:@"https://example.org/"] ]];
    ASSERT_STR_EQ(asked().UTF8String, "open https://example.org/\n");
    [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
}

void run_win32_workspace_tests(void) {
    RUN_TEST(test_workspace_open_url);
    RUN_TEST(test_workspace_show_items);
}

#endif /* _WIN32 */
