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
    NSString *folder = [NSString stringWithFormat:@"%s/errno-%s", cr_test_scratch_dir(), name];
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
    int treeResult = _CRPlatformRemoveTree(folder.UTF8String);
    NSError *error = nil;
    BOOL removed = [[NSFileManager defaultManager] removeItemAtPath:folder error:&error];
    CloseHandle(handle);
    ASSERT_EQ(result, EBUSY);
    ASSERT_EQ(treeResult, EBUSY);
    ASSERT_TRUE(!removed);
    ASSERT_STR_EQ(error.domain.UTF8String, "NSCocoaErrorDomain");
    ASSERT_EQ(error.code, NSFileWriteUnknownError);
    ASSERT_EQ([error.userInfo[NSUnderlyingErrorKey] code], EBUSY);
    ASSERT_TRUE(GetFileAttributesA(folder.UTF8String) != INVALID_FILE_ATTRIBUTES);

    ASSERT_EQ(_CRPlatformRemove(file.UTF8String), 0);
    ASSERT_EQ(_CRPlatformRemove(folder.UTF8String), 0);
}

/* A whole tree goes, a read-only file in it too; a junction in it is removed, not what it leads to; new files are
   made only where there is nothing; a file replaces another */
static void test_remove_tree_create_and_replace(void) {
    NSString *folder = files_folder("tree");
    NSString *kept = files_folder("tree-kept");
    ASSERT_EQ(_CRPlatformMakeDirectory(in_folder(folder, "sub")), 0);
    FILE *fp = _CRPlatformFopen(in_folder(folder, "sub/read-only"), "wb");
    ASSERT_TRUE(fp != NULL);
    fclose(fp);
    ASSERT_TRUE(SetFileAttributesA(in_folder(folder, "sub/read-only"), FILE_ATTRIBUTE_READONLY));
    /* (a directory symbolic link needs a privilege; a junction is what a program can make, through mklink /J) */
    NSString *link = [[folder stringByAppendingString:@"/junction"] stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
    NSString *target = [kept stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
    NSString *junction = [NSString stringWithFormat:@"cmd /c mklink /J \"%@\" \"%@\" >NUL 2>NUL", link, target];
    BOOL hasJunction = system(junction.UTF8String) == 0 &&
                       GetFileAttributesA(in_folder(folder, "junction")) != INVALID_FILE_ATTRIBUTES;
    ASSERT_EQ(_CRPlatformRemoveTree(folder.UTF8String), 0);
    ASSERT_TRUE(GetFileAttributesA(folder.UTF8String) == INVALID_FILE_ATTRIBUTES);
    ASSERT_TRUE(GetFileAttributesA(in_folder(kept, "file")) != INVALID_FILE_ATTRIBUTES);
    if (!hasJunction) fprintf(stderr, "  (no junction could be made: that part was not tried)\n");
    ASSERT_EQ(_CRPlatformRemoveTree(in_folder(kept, "none")), ENOENT);

    int error = 0;
    ASSERT_TRUE(_CRPlatformCreateFile(in_folder(kept, "file"), &error) == NULL);
    ASSERT_EQ(error, EEXIST);
    ASSERT_TRUE(_CRPlatformCreateFile(kept.UTF8String, &error) == NULL);
    ASSERT_EQ(error, EEXIST);
    ASSERT_TRUE(_CRPlatformCreateFile(in_folder(kept, "none/new"), &error) == NULL);
    ASSERT_EQ(error, ENOENT);
    fp = _CRPlatformCreateFile(in_folder(kept, "new"), &error);
    ASSERT_TRUE(fp != NULL);
    fputs("new", fp);
    fclose(fp);
    ASSERT_EQ(_CRPlatformReplaceFile(in_folder(kept, "new"), in_folder(kept, "file")), 0);
    ASSERT_TRUE(GetFileAttributesA(in_folder(kept, "new")) == INVALID_FILE_ATTRIBUTES);
    ASSERT_EQ(_CRPlatformMakeDirectory(in_folder(kept, "dir")), 0);
    ASSERT_EQ(_CRPlatformReplaceFile(in_folder(kept, "file"), in_folder(kept, "dir")), EISDIR);
    ASSERT_EQ(_CRPlatformRemoveTree(kept.UTF8String), 0);
}

/* An atomic write replaces a junction, not what is in the folder it leads to */
static void test_atomic_write_replaces_a_junction(void) {
    NSString *folder = files_folder("junction");
    NSString *kept = files_folder("junction-kept");
    NSString *path = [folder stringByAppendingString:@"/link"];
    ASSERT_EQ(_CRPlatformIsLink(kept.UTF8String), 0);
    ASSERT_EQ(_CRPlatformIsLink(path.UTF8String), 0);
    NSString *link = [path stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
    NSString *target = [kept stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
    NSString *junction = [NSString stringWithFormat:@"cmd /c mklink /J \"%@\" \"%@\" >NUL 2>NUL", link, target];
    BOOL hasJunction = system(junction.UTF8String) == 0 && _CRPlatformIsLink(path.UTF8String);
    NSError *error = nil;
    BOOL plain = hasJunction && [@"new" writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    BOOL atomic = !hasJunction || [@"new" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error];
    DWORD attributes = GetFileAttributesA(path.UTF8String);
    NSUInteger names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL].count;
    BOOL insideStays = GetFileAttributesA(in_folder(kept, "file")) != INVALID_FILE_ATTRIBUTES;
    ASSERT_EQ(_CRPlatformRemoveTree(folder.UTF8String), 0);
    ASSERT_EQ(_CRPlatformRemoveTree(kept.UTF8String), 0);
    ASSERT_TRUE(insideStays);
    if (!hasJunction) SKIP_TEST("no junction could be made");
    ASSERT_TRUE(!plain);
    if (!atomic) fprintf(stderr, "  %s\n", error.description.UTF8String);
    ASSERT_TRUE(atomic);
    ASSERT_TRUE(!(attributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)));
    ASSERT_EQ(names, 2); /* the file of the folder and the new one: the link has not stayed under another name */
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
    RUN_TEST(test_remove_tree_create_and_replace);
    RUN_TEST(test_atomic_write_replaces_a_junction);
    RUN_TEST(test_list_directory_errors);
    RUN_TEST(test_access_errors);
}

#endif /* _WIN32 */
