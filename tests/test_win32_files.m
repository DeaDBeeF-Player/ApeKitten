/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The errno values of the file functions of _CRPlatform.h on Windows: those which the POSIX functions give */

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#import <Foundation/Foundation.h>
#import "test_harness.h"
#include "Foundation/_CRPlatform.h"
#include <errno.h>
#include <stdlib.h>

/* A new directory with the file "file" in it */
static NSString *files_folder(const char *name) {
    const char *build = getenv("CR_TEST_FILES");
    NSString *folder = [NSString stringWithFormat:@"%s/errno-%s", build ? build : ".", name];
    _CRPlatformMakeDirectory(folder.UTF8String);
    FILE *fp = _CRPlatformFopen([folder stringByAppendingString:@"/file"].UTF8String, "wb");
    if (fp) fclose(fp);
    return folder;
}

static const char *in_folder(NSString *folder, const char *name) {
    return [NSString stringWithFormat:@"%@/%s", folder, name].UTF8String;
}

static void count_name(const char *name, void *context) {
    (void)name;
    ++*(int *)context;
}

static int list(const char *path) {
    int count = 0;
    return _CRPlatformListDirectory(path, count_name, &count);
}

static void test_stat_errors(void) {
    NSString *folder = files_folder("stat");
    int directory = -1;
    ASSERT_EQ(_CRPlatformStat(in_folder(folder, "file"), &directory), 0);
    ASSERT_EQ(directory, 0);
    ASSERT_EQ(_CRPlatformStat(in_folder(folder, "none"), NULL), ENOENT);
    ASSERT_EQ(_CRPlatformStat(in_folder(folder, "none/name"), NULL), ENOENT);
    ASSERT_EQ(_CRPlatformStat(in_folder(folder, "none/"), NULL), ENOENT);
    ASSERT_EQ(_CRPlatformStat("", NULL), ENOENT);
    ASSERT_EQ(_CRPlatformStat("//no-such-host/share/name", NULL), ENOENT);
    ASSERT_EQ(_CRPlatformStat(in_folder(folder, "file/name"), NULL), ENOTDIR);
    ASSERT_EQ(_CRPlatformStat(in_folder(folder, "file/name/more"), NULL), ENOTDIR);
    ASSERT_EQ(_CRPlatformStat(in_folder(folder, "file/"), NULL), ENOTDIR);
    _CRPlatformRemove(in_folder(folder, "file"));
    _CRPlatformRemove(folder.UTF8String);
}

static void test_make_directory_errors(void) {
    NSString *folder = files_folder("mkdir");
    ASSERT_EQ(_CRPlatformMakeDirectory(folder.UTF8String), EEXIST);
    ASSERT_EQ(_CRPlatformMakeDirectory(in_folder(folder, "file")), EEXIST);
    ASSERT_EQ(_CRPlatformMakeDirectory("C:/"), EEXIST);
    ASSERT_EQ(_CRPlatformMakeDirectory(in_folder(folder, "none/name")), ENOENT);
    ASSERT_EQ(_CRPlatformMakeDirectory(in_folder(folder, "file/name")), ENOTDIR);
    ASSERT_EQ(_CRPlatformMakeDirectory(in_folder(folder, "file/name/more")), ENOTDIR);
    _CRPlatformRemove(in_folder(folder, "file"));
    _CRPlatformRemove(folder.UTF8String);
}

static void test_remove_errors(void) {
    NSString *folder = files_folder("remove");
    ASSERT_EQ(_CRPlatformRemove(in_folder(folder, "none")), ENOENT);
    ASSERT_EQ(_CRPlatformRemove(in_folder(folder, "file/name")), ENOTDIR);
    ASSERT_EQ(_CRPlatformRemove(folder.UTF8String), ENOTEMPTY);

    /* open in a way which does not let others delete it */
    NSString *file = [folder stringByAppendingString:@"/file"];
    HANDLE handle = CreateFileA(file.UTF8String, GENERIC_READ, 0, NULL, OPEN_EXISTING, 0, NULL);
    ASSERT_TRUE(handle != INVALID_HANDLE_VALUE);
    int result = _CRPlatformRemove(file.UTF8String);
    CloseHandle(handle);
    ASSERT_EQ(result, EBUSY);

    NSError *error = nil;
    ASSERT_TRUE(![[NSFileManager defaultManager] removeItemAtPath:folder error:&error]);
    ASSERT_STR_EQ(error.domain.UTF8String, "NSPOSIXErrorDomain");
    ASSERT_EQ(error.code, ENOTEMPTY);

    ASSERT_EQ(_CRPlatformRemove(file.UTF8String), 0);
    ASSERT_EQ(_CRPlatformRemove(folder.UTF8String), 0);
}

static void test_list_directory_errors(void) {
    NSString *folder = files_folder("list");
    ASSERT_EQ(list(folder.UTF8String), 0);
    ASSERT_EQ(list(in_folder(folder, "none")), ENOENT);
    ASSERT_EQ(list(""), ENOENT);
    ASSERT_EQ(list(in_folder(folder, "file")), ENOTDIR);
    ASSERT_EQ(list(in_folder(folder, "file/name")), ENOTDIR);
    _CRPlatformRemove(in_folder(folder, "file"));
    _CRPlatformRemove(folder.UTF8String);
}

/* Takes all rights to the directory away, or gives them back, through a handle which was opened before */
static BOOL set_access(HANDLE directory, BOOL allowed) {
    ACL empty;
    SECURITY_DESCRIPTOR descriptor;
    if (!InitializeAcl(&empty, sizeof(empty), ACL_REVISION) ||
        !InitializeSecurityDescriptor(&descriptor, SECURITY_DESCRIPTOR_REVISION) ||
        /* no DACL lets everybody do everything, an empty one nobody anything */
        !SetSecurityDescriptorDacl(&descriptor, TRUE, allowed ? NULL : &empty, FALSE)) {
        return NO;
    }
    return SetKernelObjectSecurity(directory, DACL_SECURITY_INFORMATION, &descriptor) != 0;
}

/* (no such test for stat: wine answers "not found" for what is in a directory without access) */
static void test_access_errors(void) {
    NSString *folder = files_folder("access");
    HANDLE handle = CreateFileA(folder.UTF8String, WRITE_DAC, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
    ASSERT_TRUE(handle != INVALID_HANDLE_VALUE);
    ASSERT_TRUE(set_access(handle, NO));
    int listed = list(folder.UTF8String);
    int made = _CRPlatformMakeDirectory(in_folder(folder, "new"));
    BOOL restored = set_access(handle, YES);
    CloseHandle(handle);
    ASSERT_TRUE(restored);
    ASSERT_EQ(listed, EACCES);
    ASSERT_EQ(made, EACCES);
    ASSERT_EQ(_CRPlatformRemove(in_folder(folder, "file")), 0);
    ASSERT_EQ(_CRPlatformRemove(folder.UTF8String), 0);
}

void run_win32_file_tests(void) {
    printf("Running Win32 file tests...\n");
    RUN_TEST(test_stat_errors);
    RUN_TEST(test_make_directory_errors);
    RUN_TEST(test_remove_errors);
    RUN_TEST(test_list_directory_errors);
    RUN_TEST(test_access_errors);
}

#endif /* _WIN32 */
