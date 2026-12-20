/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The system calls of the trash code (CRWorkspace.m). The test program links a mock in their place and not this file,
   so that no test can trash anything. */

#import "_cr_internal_gtk.h"
#include <sys/stat.h>

int _CRSystemStat(const char *path, struct stat *info) {
    return lstat(path, info);
}

gboolean _CRSystemTrash(GFile *file, GError **error) {
    return g_file_trash(file, NULL, error);
}

char *_CRSystemTrashDirectory(void) {
    return g_build_filename(g_get_user_data_dir(), "Trash", NULL);
}
