/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What tests/test_recycle.m asks of the Windows mock of the shell (tests/win32/trash_mock.cpp) */
#ifndef APEKITTEN_TESTS_TRASH_MOCK_H
#define APEKITTEN_TESTS_TRASH_MOCK_H

#include <windows.h>

#ifdef __cplusplus
extern "C" {
#endif

/* How the shell of the mock behaves. A zeroed one recycles every item. */
typedef struct {
    long new_operation;   /* HRESULT of making the IFileOperation */
    long new_item;        /* HRESULT of parsing a path */
    long delete_item;     /* HRESULT of DeleteItem */
    long perform;         /* HRESULT of PerformOperations */
    long result;          /* HRESULT the sink is told for the item */
    int permanent;        /* the shell means to delete for good: no TSF_DELETE_RECYCLE_IF_POSSIBLE */
    int aborted;          /* GetAnyOperationsAborted */
    int network_drive;    /* GetDriveTypeW says DRIVE_REMOTE */
} CRShellMock;

/* What was asked of it */
typedef struct {
    int operations, items, deletes, performed, completed; /* completed: deletions the sink did not veto */
    DWORD flags;             /* of SetOperationFlags */
    wchar_t path[600];       /* the last one parsed */
    wchar_t drive_root[8];   /* the last one asked for */
    int dialog_refused;      /* no dialog could be created while the operation ran */
    int window_allowed;      /* other windows could */
} CRShellMockLog;

/* Starts over with the behaviour. Every mocked call before the first one aborts the program. */
void cr_shell_mock_arm(const CRShellMock *mock);
const CRShellMockLog *cr_shell_mock_log(void);

#ifdef __cplusplus
}
#endif

#endif /* APEKITTEN_TESTS_TRASH_MOCK_H */
