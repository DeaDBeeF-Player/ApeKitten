/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The sample programs next to the test program, run as a user would: the dialog is found by the process it belongs to,
 * its button is pressed with a message, and the program has to end with 0.
 *
 * CR_TEST_SHOTS (a folder): hello-alert.png, a picture of the dialog (its own window only), is written there.
 */
#ifdef _WIN32

#import <Foundation/Foundation.h>
#import "win32/test_png.h"
#import "../ApeKitten/AppKit/win32/_cr_win32.h"
#import "test_harness.h"
#include <windows.h>
#include <commctrl.h>
#include <stdlib.h>
#include <wchar.h>

typedef struct {
    DWORD process;
    HWND dialog;
} FindDialog;

static WINBOOL CALLBACK find_dialog(HWND hwnd, LPARAM lparam) {
    FindDialog *find = (FindDialog *)lparam;
    DWORD process = 0;
    WCHAR name[32] = { 0 };
    GetWindowThreadProcessId(hwnd, &process);
    GetClassNameW(hwnd, name, 32);
    if (process == find->process && IsWindowVisible(hwnd) && wcscmp(name, L"#32770") == 0) {
        find->dialog = hwnd;
        return FALSE;
    }
    return TRUE;
}

/* Loads a DLL into a process started here */
static int load_into(HANDLE process, const WCHAR *dll) {
    SIZE_T bytes = (wcslen(dll) + 1) * sizeof(WCHAR);
    void *remote = VirtualAllocEx(process, NULL, bytes, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!remote || !WriteProcessMemory(process, remote, dll, bytes, NULL)) return 0;
    LPTHREAD_START_ROUTINE load =
        (LPTHREAD_START_ROUTINE)(void *)GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "LoadLibraryW");
    HANDLE thread = CreateRemoteThread(process, NULL, 0, load, remote, 0, NULL);
    if (!thread) return 0;
    WaitForSingleObject(thread, 10000);
    CloseHandle(thread);
    return 1;
}

/* The picture capture_window.c made, as a PNG. NO if there is none, or it is in one colour. */
static int save_picture(const WCHAR *raw, const char *path) {
    FILE *in = NULL;
    for (int i = 0; i < 100 && !in; i++) {
        in = _wfopen(raw, L"rb");
        if (!in) Sleep(100);
    }
    if (!in) return 0;
    int32_t size[2] = { 0, 0 };
    CGContextRef context = NULL;
    if (fread(size, sizeof(size), 1, in) == 1 && size[0] > 0 && size[1] > 0) {
        context = CGBitmapContextCreateARGB32((size_t)size[0], (size_t)size[1]);
    }
    if (!context) {
        fclose(in);
        return 0;
    }
    CGImageRef image = CGBitmapContextCreateImage(context);
    size_t stride;
    unsigned char *pixels = _cr_image_pixels(image, &stride);
    int varied = 0, complete = 1;
    for (int y = 0; y < size[1]; y++) {
        uint32_t *row = (uint32_t *)(void *)(pixels + (size_t)y * stride);
        if (fread(row, 4, (size_t)size[0], in) != (size_t)size[0]) complete = 0;
        for (int x = 0; x < size[0]; x++) {
            row[x] |= 0xFF000000u; /* GDI leaves the alpha at 0 */
            if (row[x] != ((uint32_t *)(void *)pixels)[0]) varied = 1;
        }
    }
    fclose(in);
    NSData *data = png_data(image);
    FILE *file = fopen(path, "wb");
    if (file) {
        fwrite(data.bytes, 1, data.length, file);
        fclose(file);
    }
    CGImageRelease(image);
    CGContextRelease(context);
    return file != NULL && varied && complete;
}

static void test_hello_alert(void) {
    WCHAR program[MAX_PATH], dll[MAX_PATH], raw[MAX_PATH];
    DWORD length = GetModuleFileNameW(NULL, program, MAX_PATH);
    while (length > 0 && program[length - 1] != L'\\') length--;
    ASSERT_TRUE(length > 0 && length + 40 < MAX_PATH);
    wcscpy(program + length, L"hello-alert.exe");
    wcsncpy(dll, program, length);
    wcscpy(dll + length, L"capture-window.dll");
    wcscpy(raw, dll);
    wcscat(raw, L".raw");
    DeleteFileW(raw);

    STARTUPINFOW startup = { .cb = sizeof(startup) };
    PROCESS_INFORMATION process;
    ASSERT_TRUE(CreateProcessW(program, NULL, NULL, NULL, FALSE, 0, NULL, NULL, &startup, &process));

    FindDialog find = { process.dwProcessId, NULL };
    DWORD exited = WAIT_TIMEOUT;
    for (int i = 0; i < 300 && !find.dialog && exited == WAIT_TIMEOUT; i++) {
        EnumWindows(find_dialog, (LPARAM)&find);
        exited = WaitForSingleObject(process.hProcess, 100);
    }
    int picture = 0;
    if (find.dialog) {
        const char *folder = getenv("CR_TEST_SHOTS");
        Sleep(1000); /* until it is painted */
        if (folder) {
            NSString *path = [NSString stringWithFormat:@"%s/hello-alert.png", folder];
            picture = load_into(process.hProcess, dll) && save_picture(raw, path.UTF8String);
            DeleteFileW(raw);
        } else {
            picture = 1;
        }
        /* the first button (CRAlert.m numbers them from 100) */
        PostMessageW(find.dialog, TDM_CLICK_BUTTON, 100, 0);
        exited = WaitForSingleObject(process.hProcess, 20000);
    }
    DWORD code = 1;
    if (exited == WAIT_OBJECT_0) {
        GetExitCodeProcess(process.hProcess, &code);
    } else {
        TerminateProcess(process.hProcess, 2); /* the process started here */
    }
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    ASSERT_TRUE(find.dialog != NULL);
    ASSERT_TRUE(picture);
    ASSERT_EQ(exited, WAIT_OBJECT_0);
    ASSERT_EQ(code, 0);
}

void run_win32_sample_tests(void) {
    RUN_TEST(test_hello_alert);
}

#endif /* _WIN32 */
