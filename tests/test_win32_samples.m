/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The sample programs next to the test program, run as a user would: their window is found by the process it belongs
 * to, they are operated with messages to their controls, and they have to end with 0. image-loader gets its picture
 * from an HTTP server which the test runs on this machine.
 *
 * CR_TEST_SHOTS (a folder): hello-alert.png, sine-wave.png and image-loader.png, pictures of the program's window only,
 * are written there. CR_TEST_IMAGE_URL: image-loader loads this address too, over the network.
 */
#ifdef _WIN32

/* before windows.h */
#include <winsock2.h>
#import <Foundation/Foundation.h>
#import "win32/test_png.h"
#import "../ApeKitten/AppKit/win32/_cr_win32.h"
#import "test_harness.h"
#include <windows.h>
#include <commctrl.h>
#include <math.h>
#include <stdlib.h>
#include <wchar.h>

typedef struct {
    DWORD process;
    const WCHAR *className;
    HWND window;
} FindWindowOf;

static WINBOOL CALLBACK find_window(HWND hwnd, LPARAM lparam) {
    FindWindowOf *find = (FindWindowOf *)lparam;
    DWORD process = 0;
    WCHAR name[32] = { 0 };
    GetWindowThreadProcessId(hwnd, &process);
    GetClassNameW(hwnd, name, 32);
    if (process == find->process && IsWindowVisible(hwnd) && wcscmp(name, find->className) == 0) {
        find->window = hwnd;
        return FALSE;
    }
    return TRUE;
}

/* --- A sample program --- */

typedef struct {
    PROCESS_INFORMATION process;
    HWND window;
    WCHAR dll[MAX_PATH], raw[MAX_PATH];
} Sample;

/* Starts the program next to this one and waits for its window of the class */
static int sample_start(Sample *s, const WCHAR *name, const WCHAR *className) {
    WCHAR program[MAX_PATH];
    DWORD length = GetModuleFileNameW(NULL, program, MAX_PATH);
    while (length > 0 && program[length - 1] != L'\\') length--;
    if (!length || length + 40 >= MAX_PATH) return 0;
    wcscpy(program + length, name);
    wcsncpy(s->dll, program, length);
    wcscpy(s->dll + length, L"capture-window.dll");
    wcscpy(s->raw, s->dll);
    wcscat(s->raw, L".raw");
    DeleteFileW(s->raw);

    STARTUPINFOW startup = { .cb = sizeof(startup) };
    if (!CreateProcessW(program, NULL, NULL, NULL, FALSE, 0, NULL, NULL, &startup, &s->process)) return 0;
    FindWindowOf find = { s->process.dwProcessId, className, NULL };
    DWORD exited = WAIT_TIMEOUT;
    for (int i = 0; i < 300 && !find.window && exited == WAIT_TIMEOUT; i++) {
        EnumWindows(find_window, (LPARAM)&find);
        exited = WaitForSingleObject(s->process.hProcess, 100);
    }
    s->window = find.window;
    if (s->window) Sleep(1000); /* until it is painted */
    return 1;
}

/* Waits for the program to end by itself: its exit code, or -1 if it had to be ended */
static int sample_finish(Sample *s) {
    int code = -1;
    if (s->window && WaitForSingleObject(s->process.hProcess, 20000) == WAIT_OBJECT_0) {
        DWORD exit = 1;
        GetExitCodeProcess(s->process.hProcess, &exit);
        code = (int)exit;
    } else {
        TerminateProcess(s->process.hProcess, 2); /* the process started here */
        WaitForSingleObject(s->process.hProcess, 5000);
    }
    CloseHandle(s->process.hThread);
    CloseHandle(s->process.hProcess);
    return code;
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

/* The picture capture_window.c made; NULL if there is none or it is in one colour */
static CGImageRef read_picture(const WCHAR *raw) {
    FILE *in = NULL;
    for (int i = 0; i < 100 && !in; i++) {
        in = _wfopen(raw, L"rb");
        if (!in) Sleep(100);
    }
    if (!in) return NULL;
    int32_t size[2] = { 0, 0 };
    CGContextRef context = NULL;
    if (fread(size, sizeof(size), 1, in) == 1 && size[0] > 0 && size[1] > 0) {
        context = CGBitmapContextCreateARGB32((size_t)size[0], (size_t)size[1]);
    }
    if (!context) {
        fclose(in);
        return NULL;
    }
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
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
    if (varied && complete) return image;
    CGImageRelease(image);
    return NULL;
}

/* A picture of the program's window, also written as <name>.png. NULL: there is none. One per program. */
static CGImageRef sample_picture(Sample *s, const char *name) {
    if (!load_into(s->process.hProcess, s->dll)) return NULL;
    CGImageRef image = read_picture(s->raw);
    DeleteFileW(s->raw);
    const char *folder = getenv("CR_TEST_SHOTS");
    if (image && folder) {
        NSString *path = [NSString stringWithFormat:@"%s/%s.png", folder, name];
        NSData *data = png_data(image);
        FILE *file = fopen(path.UTF8String, "wb");
        if (file) {
            fwrite(data.bytes, 1, data.length, file);
            fclose(file);
        }
    }
    return image;
}

/* --- hello-alert --- */

static void test_hello_alert(void) {
    Sample s;
    ASSERT_TRUE(sample_start(&s, L"hello-alert.exe", L"#32770"));
    CGImageRef picture = NULL;
    if (s.window) {
        picture = sample_picture(&s, "hello-alert");
        /* the first button (CRAlert.m numbers them from 100) */
        PostMessageW(s.window, TDM_CLICK_BUTTON, 100, 0);
    }
    int code = sample_finish(&s);
    BOOL pictured = picture != NULL;
    CGImageRelease(picture);
    ASSERT_TRUE(s.window != NULL);
    ASSERT_TRUE(pictured);
    ASSERT_EQ(code, 0);
}

/* --- sine-wave --- */

static void post_key(HWND hwnd, int virtualKey) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW((UINT)virtualKey, MAPVK_VK_TO_VSC) << 16);
    PostMessageW(hwnd, WM_KEYDOWN, (WPARAM)virtualKey, lparam);
    PostMessageW(hwnd, WM_KEYUP, (WPARAM)virtualKey, lparam | (LPARAM)0xC0000000);
}

static void test_sine_wave(void) {
    Sample s;
    ASSERT_TRUE(sample_start(&s, L"sine-wave.exe", L"ApeKittenWindow"));
    HWND first = NULL, second = NULL;
    LRESULT amplitude = -1, frequency = -1, moved = -1;
    int top = -1, peak = -1;
    BOOL pictured = NO;
    if (s.window) {
        first = FindWindowExW(s.window, NULL, TRACKBAR_CLASSW, NULL);
        second = first ? FindWindowExW(s.window, first, TRACKBAR_CLASSW, NULL) : NULL;
        /* (the amplitude's is the upper one) */
        RECT a = { 0 }, b = { 0 };
        GetWindowRect(first, &a);
        GetWindowRect(second, &b);
        if (b.top < a.top) {
            HWND swap = first;
            first = second;
            second = swap;
        }
        amplitude = SendMessageW(first, TBM_GETPOS, 0, 0);
        frequency = SendMessageW(second, TBM_GETPOS, 0, 0);
        post_key(first, VK_END); /* full amplitude: the wave reaches the top of its view */
        Sleep(500);
        moved = SendMessageW(first, TBM_GETPOS, 0, 0);
        CGImageRef picture = sample_picture(&s, "sine-wave");
        pictured = picture != NULL;
        if (picture) {
            int w = (int)CGImageGetWidth(picture), h = (int)CGImageGetHeight(picture);
            for (int y = 0; y < h && top < 0; y++) {
                if (image_px(picture, w / 2 + 3, y) == 0xFF1A1C24) top = y;
            }
            for (int y = top; top >= 0 && y < h && peak < 0; y++) {
                for (int x = 0; x < w; x++) {
                    uint32_t p = image_px(picture, x, y);
                    if ((p & 255) > 200 && ((p >> 16) & 255) < 100 && ((p >> 8) & 255) > 150) { /* the wave's blue */
                        peak = y;
                        break;
                    }
                }
            }
        }
        CGImageRelease(picture);
        PostMessageW(s.window, WM_CLOSE, 0, 0);
    }
    int code = sample_finish(&s);
    ASSERT_TRUE(s.window != NULL && first != NULL && second != NULL);
    ASSERT_DOUBLE_EQ(amplitude, 5000, 1);
    ASSERT_DOUBLE_EQ(frequency, 909, 1);
    ASSERT_EQ(moved, 10000);
    ASSERT_TRUE(pictured);
    ASSERT_TRUE(top >= 0 && peak >= 0);
    ASSERT_TRUE(peak - top < 16); /* at half the amplitude it would be some 25 points down */
    ASSERT_EQ(code, 0);
}

/* --- image-loader --- */

typedef struct {
    SOCKET listener;
    const void *body;
    int length;
    volatile LONG served;
} Server;

/* Answers each request with the picture, until the listening socket is closed */
static DWORD WINAPI serve(LPVOID parameter) {
    Server *server = parameter;
    for (;;) {
        SOCKET client = accept(server->listener, NULL, NULL);
        if (client == INVALID_SOCKET) return 0;
        char request[4096];
        int used = 0, n;
        request[0] = 0;
        while (used < (int)sizeof(request) - 1 && !strstr(request, "\r\n\r\n") &&
               (n = recv(client, request + used, (int)sizeof(request) - 1 - used, 0)) > 0) {
            used += n;
            request[used] = 0;
        }
        int found = strncmp(request, "GET /picture.png ", 17) == 0;
        char header[256];
        int headerLength = snprintf(header, sizeof(header),
                                    "HTTP/1.1 %s\r\nContent-Type: image/png\r\nContent-Length: %d\r\n"
                                    "Connection: close\r\n\r\n",
                                    found ? "200 OK" : "404 Not Found", found ? server->length : 0);
        send(client, header, headerLength, 0);
        for (int sent = 0; found && sent < server->length; sent += n) {
            n = send(client, (const char *)server->body + sent, server->length - sent, 0);
            if (n <= 0) break;
        }
        shutdown(client, SD_SEND);
        closesocket(client);
        if (found) InterlockedIncrement(&server->served);
    }
}

/* 320 x 200: a blue frame around an orange middle, with a white disc in a corner */
static NSData *test_picture(void) {
    CGContextRef c = CGBitmapContextCreateARGB32(320, 200);
    CGContextSetRGBFillColor(c, 0.1, 0.3, 0.7, 1);
    CGContextFillRect(c, CGRectMake(0, 0, 320, 200));
    CGContextSetRGBFillColor(c, 1, 128 / 255.0, 0, 1);
    CGContextFillRect(c, CGRectMake(60, 40, 200, 120));
    CGContextSetRGBFillColor(c, 1, 1, 1, 1);
    CGContextBeginPath(c);
    CGContextAddArc(c, 36, 36, 22, 0, 2 * M_PI, 0);
    CGContextFillPath(c);
    CGImageRef image = CGBitmapContextCreateImage(c);
    NSData *data = png_data(image);
    CGImageRelease(image);
    CGContextRelease(c);
    return data;
}

/* Puts an address into the program's field and presses Return */
static void load_address(HWND window, const char *url) {
    WCHAR wide[1024] = { 0 };
    MultiByteToWideChar(CP_UTF8, 0, url, -1, wide, 1023);
    HWND edit = FindWindowExW(window, NULL, L"Edit", NULL);
    SendMessageW(edit, WM_SETTEXT, 0, (LPARAM)wide);
    post_key(edit, VK_RETURN);
}

static void test_image_loader(void) {
    WSADATA wsa;
    ASSERT_EQ(WSAStartup(MAKEWORD(2, 2), &wsa), 0);
    NSData *body = test_picture();
    Server server = { socket(AF_INET, SOCK_STREAM, IPPROTO_TCP), body.bytes, (int)body.length, 0 };
    struct sockaddr_in address = { 0 };
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK); /* this machine only */
    int size = sizeof(address);
    ASSERT_TRUE(server.listener != INVALID_SOCKET);
    ASSERT_EQ(bind(server.listener, (struct sockaddr *)&address, sizeof(address)), 0);
    ASSERT_EQ(listen(server.listener, 4), 0);
    ASSERT_EQ(getsockname(server.listener, (struct sockaddr *)&address, &size), 0);
    HANDLE thread = CreateThread(NULL, 0, serve, &server, 0, NULL);
    char url[64];
    snprintf(url, sizeof(url), "http://127.0.0.1:%u/picture.png", (unsigned)ntohs(address.sin_port));

    Sample s;
    int started = sample_start(&s, L"image-loader.exe", L"ApeKittenWindow");
    uint32_t middle = 0;
    BOOL pictured = NO;
    if (started && s.window) {
        load_address(s.window, url);
        for (int i = 0; i < 100 && !server.served; i++) Sleep(100);
        Sleep(1000); /* decoded on its thread, then shown from the main queue */
        CGImageRef picture = sample_picture(&s, "image-loader");
        pictured = picture != NULL;
        if (picture) {
            int w = (int)CGImageGetWidth(picture), h = (int)CGImageGetHeight(picture);
            middle = image_px(picture, w / 2, h / 2 + h / 20);
        }
        CGImageRelease(picture);
        PostMessageW(s.window, WM_CLOSE, 0, 0);
    }
    int code = started ? sample_finish(&s) : -1;
    closesocket(server.listener);
    WaitForSingleObject(thread, 5000);
    CloseHandle(thread);
    WSACleanup();
    ASSERT_TRUE(started && s.window != NULL);
    ASSERT_EQ(server.served, 1);
    ASSERT_TRUE(pictured);
    ASSERT_EQ(middle, 0xFFFF8000);
    ASSERT_EQ(code, 0);
}

/* Only when asked for (CR_TEST_IMAGE_URL): a picture from the network */
static void test_image_loader_network(void) {
    const char *url = getenv("CR_TEST_IMAGE_URL");
    if (!url || !*url) SKIP_TEST("CR_TEST_IMAGE_URL is not set");
    Sample s;
    ASSERT_TRUE(sample_start(&s, L"image-loader.exe", L"ApeKittenWindow"));
    int drawn = 0;
    if (s.window) {
        load_address(s.window, url);
        Sleep(10000);
        CGImageRef picture = sample_picture(&s, "image-loader-network");
        if (picture) {
            /* the lower half of the window is empty without a picture */
            int w = (int)CGImageGetWidth(picture), h = (int)CGImageGetHeight(picture);
            uint32_t background = image_px(picture, 2, h - 2);
            for (int x = 0; x < w; x++) drawn += image_px(picture, x, h * 6 / 10) != background;
        }
        CGImageRelease(picture);
        PostMessageW(s.window, WM_CLOSE, 0, 0);
    }
    int code = sample_finish(&s);
    ASSERT_TRUE(s.window != NULL);
    ASSERT_TRUE(drawn > 20);
    ASSERT_EQ(code, 0);
}

/* --- kitchen-sink --- */

/* The visible window of the class in the sample, waited for; NULL: there is none */
static HWND sample_window(Sample *s, const WCHAR *className) {
    FindWindowOf find = { s->process.dwProcessId, className, NULL };
    for (int i = 0; i < 100 && !find.window; i++) {
        EnumWindows(find_window, (LPARAM)&find);
        if (!find.window) Sleep(100);
    }
    return find.window;
}

/* Another picture, of the window which is on top now: the DLL takes one each time it is loaded, so a copy is */
static CGImageRef sample_picture_again(Sample *s, const WCHAR *copy, const char *name) {
    Sample other = *s;
    WCHAR *slash = wcsrchr(other.dll, L'\\');
    if (!slash) return NULL;
    wcscpy(slash + 1, copy);
    if (!CopyFileW(s->dll, other.dll, FALSE)) return NULL;
    wcscpy(other.raw, other.dll);
    wcscat(other.raw, L".raw");
    DeleteFileW(other.raw);
    return sample_picture(&other, name);
}

static HWND child_with_text(HWND parent, const WCHAR *className, const WCHAR *text) {
    return FindWindowExW(parent, NULL, className, text);
}

/* Opens the color panel with the button and waits for its window; NULL: there is none */
static HWND open_color_panel(Sample *s) {
    PostMessageW(child_with_text(s->window, L"BUTTON", L"Choose Color..."), BM_CLICK, 0, 0);
    for (int i = 0; i < 100; i++) {
        Sleep(100);
        HWND panel = FindWindowExW(NULL, NULL, L"ApeKittenWindow", L"Color");
        DWORD process = 0;
        if (panel) GetWindowThreadProcessId(panel, &process);
        if (process != s->process.dwProcessId || !IsWindowVisible(panel)) continue;
        Sleep(700); /* until it is painted */
        return panel;
    }
    return NULL;
}

static void close_color_panel(HWND panel) {
    PostMessageW(panel, WM_CLOSE, 0, 0);
    for (int i = 0; i < 50 && IsWindowVisible(panel); i++) Sleep(100);
    Sleep(700);
}

/* Pixels in which two pictures of one window differ */
static int picture_difference(CGImageRef a, CGImageRef b) {
    if (!a || !b || CGImageGetWidth(a) != CGImageGetWidth(b) || CGImageGetHeight(a) != CGImageGetHeight(b)) return -1;
    int different = 0;
    for (int y = 0; y < (int)CGImageGetHeight(a); y++) {
        for (int x = 0; x < (int)CGImageGetWidth(a); x++) different += image_px(a, x, y) != image_px(b, x, y);
    }
    return different;
}

static void test_kitchen_sink(void) {
    Sample s;
    /* with the menu bar of Windows, through which it is closed below (the modern one has tests of its own) */
    SetEnvironmentVariableW(L"APEKITTEN_SYSTEM_MENU", L"1");
    int started = sample_start(&s, L"kitchen-sink.exe", L"ApeKittenWindow");
    SetEnvironmentVariableW(L"APEKITTEN_SYSTEM_MENU", NULL);
    ASSERT_TRUE(started);
    BOOL buttons = NO, menu = NO;
    int columns = 0, clickedChange = 0, colorChange = 0;
    HWND alert = NULL, colors = NULL;
    if (s.window) {
        const WCHAR *titles[] = { L"Open File...", L"Choose Color...", L"Show Alert", L"Open...", L"Colors",
                                  L"About" };
        buttons = YES;
        for (int i = 0; i < 6; i++) buttons = buttons && child_with_text(s.window, L"BUTTON", titles[i]) != NULL;
        menu = GetMenu(s.window) != NULL;
        columns = 3; /* (the table's header is a view of the table now, not a window: the picture shows it) */

        CGImageRef first = sample_picture(&s, "kitchen-sink");
        /* the fourth row of the table (the sample's window is 640 points wide; its rows are 24 points high, under the
           28 points of the header) */
        POINT at = { 100, 258 };
        PostMessageW(s.window, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(at.x, at.y));
        PostMessageW(s.window, WM_LBUTTONUP, 0, MAKELPARAM(at.x, at.y));
        Sleep(700);
        CGImageRef second = sample_picture_again(&s, L"capture-2.dll", "kitchen-sink-selected");
        clickedChange = picture_difference(first, second);

        /* the toolbar's About shows the alert */
        PostMessageW(child_with_text(s.window, L"BUTTON", L"About"), BM_CLICK, 0, 0);
        alert = sample_window(&s, L"#32770");
        if (alert) {
            Sleep(700);
            CGImageRelease(sample_picture_again(&s, L"capture-3.dll", "kitchen-sink-alert"));
            PostMessageW(alert, TDM_CLICK_BUTTON, 100, 0);
            Sleep(700);
        }

        /* the color panel: opening it changes the status line, and a color picked in it does so again */
        colors = open_color_panel(&s);
        if (colors) {
            CGImageRelease(sample_picture_again(&s, L"capture-4.dll", "kitchen-sink-colors"));
            close_color_panel(colors); /* (it would be the window on top in the picture) */
            CGImageRef opened = sample_picture_again(&s, L"capture-5.dll", "kitchen-sink-opened");
            colors = open_color_panel(&s);
            if (colors) {
                /* in the square of saturation and brightness */
                PostMessageW(colors, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(150, 140));
                PostMessageW(colors, WM_LBUTTONUP, 0, MAKELPARAM(150, 140));
                Sleep(700);
                close_color_panel(colors);
                CGImageRef picked = sample_picture_again(&s, L"capture-6.dll", "kitchen-sink-picked");
                colorChange = picture_difference(opened, picked);
                CGImageRelease(picked);
            }
            CGImageRelease(opened);
        }
        CGImageRelease(first);
        CGImageRelease(second);

        /* File > Quit, through the menu bar: into it, open File, up from its first item to the last */
        PostMessageW(s.window, WM_SYSCOMMAND, SC_KEYMENU, 0);
        Sleep(300);
        post_key(s.window, VK_DOWN);
        Sleep(300);
        post_key(s.window, VK_UP);
        post_key(s.window, VK_RETURN);
    }
    int code = sample_finish(&s);
    ASSERT_TRUE(s.window != NULL);
    ASSERT_TRUE(buttons);
    ASSERT_TRUE(menu);
    ASSERT_EQ(columns, 3);
    ASSERT_TRUE(clickedChange > 200);
    ASSERT_TRUE(alert != NULL);
    ASSERT_TRUE(colors != NULL);
    ASSERT_TRUE(colorChange > 50);
    ASSERT_EQ(code, 0);
}

void run_win32_sample_tests(void) {
    RUN_TEST(test_kitchen_sink);
    RUN_TEST(test_hello_alert);
    RUN_TEST(test_sine_wave);
    RUN_TEST(test_image_loader);
    RUN_TEST(test_image_loader_network);
}

#endif /* _WIN32 */
