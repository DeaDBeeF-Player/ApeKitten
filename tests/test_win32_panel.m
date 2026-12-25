/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The file panels (NSOpenPanel, NSSavePanel) on Windows: what a panel asks for, as the shared code hands it to the
 * system's dialog (title, message, prompt, start folder, name, file types). The dialog itself is the shell's and
 * needs a person, so it is not shown (but see test_save_panel.m). Suite "win32_panel" (--suite=win32_panel).
 */
#ifdef _WIN32

#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "../ApeKitten/AppKit/backend/_crb_panel.h"
#import "test_harness.h"

static void test_a_folder_panel_asks_for_its_title_prompt_and_folder(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = YES;
    panel.title = @"Add Folder";
    panel.prompt = @"Add";
    panel.directoryURL = [NSURL fileURLWithPath:@"C:/Music"];
    _CRFileDialogRequest *r = [panel _cr_fileDialogRequest];
    ASSERT_TRUE(!r.save && r.directories && r.multiple);
    ASSERT_STR_EQ(r.title.UTF8String, "Add Folder");
    ASSERT_STR_EQ(r.prompt.UTF8String, "Add");
    ASSERT_STR_EQ(r.directory.UTF8String, "C:/Music");
    ASSERT_EQ((int)r.extensions.count, 0);
}

static void test_a_panel_without_title_has_a_default_one(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *folder = [NSOpenPanel openPanel];
    folder.canChooseFiles = NO;
    folder.canChooseDirectories = YES;
    _CRFileDialogRequest *r = [folder _cr_fileDialogRequest];
    ASSERT_STR_EQ(r.title.UTF8String, "Select Folder");
    ASSERT_TRUE(r.prompt == nil);
    /* r.directory is the folder of the last accepted dialog of the process (state of earlier tests), so not checked */
    NSOpenPanel *files = [NSOpenPanel openPanel];
    ASSERT_STR_EQ([files _cr_fileDialogRequest].title.UTF8String, "Open");
    files.message = @"Choose a file";
    r = [files _cr_fileDialogRequest];
    ASSERT_STR_EQ(r.title.UTF8String, "Choose a file");
    ASSERT_TRUE(r.message == nil);
    files.title = @"Open Music";
    r = [files _cr_fileDialogRequest];
    ASSERT_STR_EQ(r.title.UTF8String, "Open Music");
    ASSERT_STR_EQ(r.message.UTF8String, "Choose a file");
}

static void test_allowed_file_types_are_plain_lower_case_extensions(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedFileTypes = @[@"mp3", @".FLAC", @"*", @"mp3"];
    panel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"ogg"]];
    NSArray *ext = [panel _cr_fileDialogRequest].extensions;
    ASSERT_EQ((int)ext.count, 3);
    ASSERT_STR_EQ([ext[0] UTF8String], "mp3");
    ASSERT_STR_EQ([ext[1] UTF8String], "flac");
    ASSERT_STR_EQ([ext[2] UTF8String], "ogg");
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    ASSERT_EQ((int)[panel _cr_fileDialogRequest].extensions.count, 0);
}

static void test_a_save_panel_asks_for_its_name_and_may_create_folders(void) {
    [NSApplication sharedApplication];
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.nameFieldStringValue = @"list.m3u";
    _CRFileDialogRequest *r = [panel _cr_fileDialogRequest];
    ASSERT_TRUE(r.save && r.canCreateDirectories);
    ASSERT_STR_EQ(r.title.UTF8String, "Save");
    ASSERT_STR_EQ(r.name.UTF8String, "list.m3u");
    ASSERT_TRUE(![[NSOpenPanel openPanel] _cr_fileDialogRequest].canCreateDirectories);
}

static void test_the_chosen_folders_are_all_in_urls_and_the_first_is_the_url(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = YES;
    [panel _cr_takeChosenPaths:@[@"C:/Music/one", @"C:/Music/two", @"C:/Music/three"]];
    ASSERT_EQ((int)panel.URLs.count, 3);
    ASSERT_TRUE(panel.URL != nil && [panel.URL isEqual:panel.URLs[0]]);
    ASSERT_TRUE([panel.URLs[2] isEqual:[NSURL fileURLWithPath:@"C:/Music/three"]]);
}

void run_win32_panel_tests(void) {
    RUN_TEST(test_the_chosen_folders_are_all_in_urls_and_the_first_is_the_url);
    RUN_TEST(test_a_folder_panel_asks_for_its_title_prompt_and_folder);
    RUN_TEST(test_a_panel_without_title_has_a_default_one);
    RUN_TEST(test_allowed_file_types_are_plain_lower_case_extensions);
    RUN_TEST(test_a_save_panel_asks_for_its_name_and_may_create_folders);
}

#endif /* _WIN32 */
