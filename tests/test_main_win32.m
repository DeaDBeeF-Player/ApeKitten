/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The test program on Windows (Makefile.windows) */

#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "win32/quiet_pump.h"
#import "win32/test_layout.h"
#import "../ApeKitten/AppKit/_CRAnimation.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/win32/_cr_win32.h"
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#include <signal.h>
#include <windows.h>

/* The scratch folder (test_harness.h): in the temporary folder of the prefix, "apekitten-tests-<process id>" */
static char g_scratch[MAX_PATH + 64];
static int g_scratch_is_ours;

static void remove_folder(const char *folder) {
    char pattern[MAX_PATH + 64];
    snprintf(pattern, sizeof(pattern), "%s/*", folder);
    WIN32_FIND_DATAA found;
    HANDLE find = FindFirstFileA(pattern, &found);
    if (find != INVALID_HANDLE_VALUE) {
        do {
            if (strcmp(found.cFileName, ".") == 0 || strcmp(found.cFileName, "..") == 0) continue;
            char path[MAX_PATH + 64];
            snprintf(path, sizeof(path), "%s/%s", folder, found.cFileName);
            if (found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) remove_folder(path);
            else DeleteFileA(path);
        } while (FindNextFileA(find, &found));
        FindClose(find);
    }
    RemoveDirectoryA(folder);
}

static void remove_scratch(void) {
    if (g_scratch_is_ours) remove_folder(g_scratch);
}

const char *cr_test_scratch_dir(void) {
    if (g_scratch[0]) return g_scratch;
    const char *given = getenv("CR_TEST_FILES");
    if (given && *given) {
        snprintf(g_scratch, sizeof(g_scratch), "%s", given);
        return g_scratch;
    }
    char temp[MAX_PATH];
    DWORD length = GetTempPathA(sizeof(temp), temp);
    if (length == 0 || length >= sizeof(temp)) strcpy(temp, "C:\\windows\\temp\\");
    snprintf(g_scratch, sizeof(g_scratch), "%sapekitten-tests-%lu", temp, (unsigned long)GetCurrentProcessId());
    for (char *p = g_scratch; *p; p++) {
        if (*p == '\\') *p = '/';
    }
    remove_folder(g_scratch); /* (what a crashed run of the same process id left) */
    if (!CreateDirectoryA(g_scratch, NULL)) {
        fprintf(stderr, "cannot make the scratch folder %s\n", g_scratch);
        exit(2);
    }
    g_scratch_is_ours = 1;
    atexit(remove_scratch);
    return g_scratch;
}

/* A crash or a hang ends the program at once, with the name of the test: wine cannot be left to it, as its debugger
   is off and after a stack overflow it ends the thread only, leaving the process to run on. */

#define TEST_LIMIT_SECONDS 60

static const char *volatile g_test_name = "(none)";
static volatile int g_test_running;
static volatile ULONGLONG g_test_since;

/* How long every test took, to find the slow ones: in milliseconds, and of these the time this process was busy, so that
   a wait can be told from work. The slowest are printed after the run, all are in the file CR_TEST_TIMES. */
typedef struct {
    const char *suite;
    const char *name;
    double wall, busy;
} TestTime;

static TestTime g_times[4096];
static size_t g_time_count;
static const char *g_suite_name = "";
static double g_wall_start, g_busy_start;

static double wall_ms(void) {
    LARGE_INTEGER now, frequency;
    QueryPerformanceCounter(&now);
    QueryPerformanceFrequency(&frequency);
    return (double)now.QuadPart * 1000 / (double)frequency.QuadPart;
}

static double busy_ms(void) {
    FILETIME created, ended;
    ULARGE_INTEGER kernel, user;
    FILETIME k, u;
    if (!GetProcessTimes(GetCurrentProcess(), &created, &ended, &k, &u)) return 0;
    kernel.LowPart = k.dwLowDateTime;
    kernel.HighPart = k.dwHighDateTime;
    user.LowPart = u.dwLowDateTime;
    user.HighPart = u.dwHighDateTime;
    return (double)(kernel.QuadPart + user.QuadPart) / 10000;
}

static int slower_first(const void *a, const void *b) {
    double x = ((const TestTime *)a)->wall, y = ((const TestTime *)b)->wall;
    return x < y ? 1 : x > y ? -1 : 0;
}

static void write_times(void) {
    const char *path = getenv("CR_TEST_TIMES");
    FILE *file = path && *path ? fopen(path, "w") : NULL;
    if (!file) return;
    fprintf(file, "# suite test milliseconds busy\n");
    for (size_t i = 0; i < g_time_count; i++) {
        fprintf(file, "%s %s %.0f %.0f\n", g_times[i].suite, g_times[i].name, g_times[i].wall, g_times[i].busy);
    }
    fclose(file);
}

static void print_slowest(const char *title, TestTime *times, size_t count, size_t most) {
    qsort(times, count, sizeof(*times), slower_first);
    printf("\n%s (seconds, busy):\n", title);
    for (size_t i = 0; i < count && i < most; i++) {
        printf("  %7.2f %7.2f  %s\n", times[i].wall / 1000, times[i].busy / 1000, times[i].name);
    }
}

void cr_test_mark(const char *name, int running) {
    g_test_since = GetTickCount64();
    g_test_name = name;
    g_test_running = running;
    if (running) {
        g_wall_start = wall_ms();
        g_busy_start = busy_ms();
    } else if (g_time_count < sizeof(g_times) / sizeof(g_times[0])) {
        TestTime time = { g_suite_name, name, wall_ms() - g_wall_start, busy_ms() - g_busy_start };
        g_times[g_time_count++] = time;
    }
}

/* Neither stdio, whose locks the failing thread may hold, nor much stack, of which an overflow leaves little */
static void die(UINT status, const char *what, unsigned long code, void *address) {
    static char message[512];
    static DWORD written;
    int length = wsprintfA(message, "\n[FAIL] %s%s: %s", g_test_running ? "" : "after ", g_test_name, what);
    if (code) length += wsprintfA(message + length, " (code 0x%08lx at %p)", code, address);
    message[length++] = '\n';
    WriteFile(GetStdHandle(STD_ERROR_HANDLE), message, (DWORD)length, &written, NULL);
    TerminateProcess(GetCurrentProcess(), status);
}

static LONG WINAPI on_stack_overflow(EXCEPTION_POINTERS *info) {
    if (info->ExceptionRecord->ExceptionCode == EXCEPTION_STACK_OVERFLOW) {
        die(3, "stack overflow", EXCEPTION_STACK_OVERFLOW, info->ExceptionRecord->ExceptionAddress);
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

static LONG WINAPI on_unhandled_exception(EXCEPTION_POINTERS *info) {
    die(3, "unhandled exception", info->ExceptionRecord->ExceptionCode, info->ExceptionRecord->ExceptionAddress);
    return EXCEPTION_EXECUTE_HANDLER;
}

/* abort(), which failed asserts and uncaught C++ exceptions end in */
static void on_abort(int signal_number) {
    (void)signal_number;
    die(3, "abort", 0, NULL);
}

static DWORD WINAPI watchdog(void *unused) {
    (void)unused;
    for (;;) {
        Sleep(1000);
        if (GetTickCount64() - g_test_since > TEST_LIMIT_SECONDS * 1000) {
            die(4, "no end within the time limit", 0, NULL);
        }
    }
    return 0;
}

static void guard_against_crashes(void) {
    AddVectoredExceptionHandler(1, on_stack_overflow);
    SetUnhandledExceptionFilter(on_unhandled_exception);
    signal(SIGABRT, on_abort);
    g_test_since = GetTickCount64();
    CloseHandle(CreateThread(NULL, 0, watchdog, NULL, 0, NULL));
}

int g_tests_run = 0;
int g_tests_failed = 0;
int g_current_test_failed = 0;
int g_tests_skipped = 0;
int g_current_test_skipped = 0;
int g_tests_expected_failed = 0;
int g_tests_unexpected_passed = 0;
int g_tests_leaked_windows = 0;

int cr_test_expects_failure(const char *name) {
    (void)name;
    return 0;
}

/* The visible top-level windows of this process (test_harness.h): counted, described and hidden */
typedef struct {
    char *report;
    size_t size;
    size_t used;
    int count;
} LeftoverWindows;

static WINBOOL CALLBACK collect_leftover_window(HWND window, LPARAM param) {
    LeftoverWindows *state = (LeftoverWindows *)param;
    DWORD process = 0;
    GetWindowThreadProcessId(window, &process);
    if (process != GetCurrentProcessId() || !IsWindowVisible(window)) return TRUE;
    char class_name[96] = "", title[96] = "";
    GetClassNameA(window, class_name, sizeof(class_name));
    GetWindowTextA(window, title, sizeof(title));
    int n = snprintf(state->report + state->used, state->size - state->used, "%s%s '%s'", state->count ? "; " : "",
                     class_name, title);
    if (n > 0 && (size_t)n < state->size - state->used) state->used += (size_t)n;
    state->count++;
    /* an NSWindow is ordered out, so that the application lets go of it (it keeps a window while it is ordered in) */
    for (NSWindow *ns in NSApp.windows) {
        if (_cr_win32_window_hwnd(ns) == window) [ns orderOut:nil];
    }
    ShowWindow(window, SW_HIDE);
    return TRUE;
}

int cr_test_hide_leftover_windows(char *report, size_t size) {
    LeftoverWindows state = { report, size, 0, 0 };
    report[0] = 0;
    EnumWindows(collect_leftover_window, (LPARAM)&state);
    return state.count;
}

extern void run_runtime_tests(void);
extern void run_runtime_thread_tests(void);
extern void run_ref_table_tests(void);
extern void run_utf_tests(void);
extern void run_string16_tests(void);
extern void run_utftext_tests(void);
extern void run_stringunicode_tests(void);
extern void run_attrstring_tests(void);
extern void run_arc_tests(void);
extern void run_msgsendsuper_tests(void);
extern void run_dispatch_tests(void);
extern void run_foundation_tests(void);
extern void run_foundation_copy_tests(void);
extern void run_foundation_types_tests(void);
extern void run_win32_drawing_tests(void);
extern void run_image_drawing_tests(void);
extern void run_affine_transform_tests(void);
extern void run_bitmap_context_tests(void);
extern void run_pdfstroke_tests(void);
extern void run_win32_window_tests(void);
extern void run_win32_repaint_tests(void);
extern void run_win32_sample_tests(void);
extern void run_win32_control_tests(void);
extern void run_win32_container_tests(void);
extern void run_win32_tabs_text_tests(void);
extern void run_win32_popover_tests(void);
extern void run_win32_cell_editing_tests(void);
extern void run_view_order_tests(void);
extern void run_stack_layout_tests(void);
extern void run_table_layout_tests(void);
extern void run_outline_view_tests(void);
extern void run_paint_clip_tests(void);
extern void run_selection_shape_tests(void);
extern void run_context_menu_outline_tests(void);
extern void run_table_dnd_tests(void);
extern void run_table_keys_tests(void);
extern void run_table_header_tests(void);
extern void run_field_selection_tests(void);
extern void run_win32_pictures_tests(void);
extern void run_table_attributed_tests(void);
extern void run_drag_image_tests(void);
extern void run_tabs_text_tests(void);
extern void run_tabsfit_tests(void);
extern void run_text_smoothing_tests(void);
extern void run_text_runs_tests(void);
extern void run_textlayout_tests(void);
extern void run_labelruns_tests(void);
extern void run_expansiontip_tests(void);
extern void run_truncation_tests(void);
extern void run_fonttraits_tests(void);
extern void run_menu_shortcuts_tests(void);
extern void run_menu_literal_tests(void);
extern void run_modernmenu_tests(void);
extern void run_menus_toolbars_tests(void);
extern void run_search_index_tests(void);
extern void run_modern_search_tests(void);
extern void run_modern_popup_tests(void);
extern void run_modern_open_tests(void);
extern void run_modern_animation_tests(void);
extern void run_modern_result_tests(void);
extern void run_modern_direction_tests(void);
extern void run_modern_reader_tests(void);
extern void run_menu_key_tests(void);
extern void run_menu_bar_visible_tests(void);
extern void run_win32_popup_tests(void);
extern void run_win32_menus_tests(void);
extern void run_toolbarmetrics_tests(void);
extern void run_button_types_tests(void);
extern void run_textutf16_tests(void);
extern void run_pasteboard_tests(void);
extern void run_view_layout_tests(void);
extern void run_progress_tests(void);
extern void run_scroll_notifications_tests(void);
extern void run_popover_fit_tests(void);
extern void run_undo_tests(void);
extern void run_localization_tests(void);
extern void run_text_signatures_tests(void);
extern void run_copying_tests(void);
extern void run_app_modal_tests(void);
extern void run_url_session_tests(void);
extern void run_win32_file_tests(void);
extern void run_about_rtf_tests(void);
extern void run_win32_about_tests(void);
extern void run_win32_panel_tests(void);
extern void run_save_panel_tests(void);
extern void run_color_panel_tests(void);
extern void run_modern_layout_tests(void);
extern void run_modern_behaviour_tests(void);
extern void run_menu_access_keys_tests(void);
extern void run_menu_alternates_tests(void);
extern void run_animation_tests(void);
extern void run_key_events_tests(void);
extern void run_focus_chain_tests(void);
extern void run_recycle_tests(void);
extern void run_win32_dll_tests(void);
extern void run_win32_action_tests(void);
extern void run_win32_icon_tests(void);
extern void run_win32_dnd_tests(void);
extern void run_win32_appearance_tests(void);
extern void run_win32_dark_tests(void);
extern void run_win32_workspace_tests(void);
extern void run_win32_sidebar_tests(void);
extern void run_win32_combo_box_tests(void);
extern void run_win32_toolbar_tests(void);
extern void run_win32_session_tests(void);
extern void run_win32_status_tests(void);
extern int run_defaults_scenario(const char *number);
extern int run_session_scenario(const char *name);

const char *g_tests_only = NULL; /* --only=a,b, see test_harness.h */

/* The suites, in the order of a full run; --suite=a,b runs the named ones ("runtime" for run_runtime_tests) */
typedef struct {
    const char *name;
    void (*run)(void);
} TestSuite;

#define SUITE(name) { #name, run_##name##_tests }
static const TestSuite g_suites[] = {
    SUITE(runtime), SUITE(runtime_thread), SUITE(ref_table), SUITE(utf), SUITE(string16), SUITE(utftext), SUITE(stringunicode), SUITE(attrstring), SUITE(arc), SUITE(msgsendsuper), SUITE(dispatch),
    SUITE(foundation), SUITE(foundation_copy), SUITE(foundation_types), SUITE(url_session), SUITE(win32_file), SUITE(recycle), SUITE(win32_drawing),
    SUITE(image_drawing), SUITE(affine_transform), SUITE(bitmap_context), SUITE(pdfstroke), SUITE(win32_window), SUITE(win32_repaint), SUITE(key_events), SUITE(focus_chain),
    SUITE(win32_control), SUITE(win32_container), SUITE(win32_tabs_text), SUITE(win32_popover),
    SUITE(win32_cell_editing), SUITE(view_order), SUITE(stack_layout), SUITE(table_layout), SUITE(outline_view), SUITE(paint_clip), SUITE(selection_shape), SUITE(context_menu_outline), SUITE(table_dnd), SUITE(table_keys), SUITE(table_header), SUITE(field_selection), SUITE(win32_pictures),
    SUITE(table_attributed), SUITE(tabs_text), SUITE(text_smoothing), SUITE(text_runs), SUITE(textlayout), SUITE(labelruns), SUITE(expansiontip), SUITE(truncation), SUITE(fonttraits), SUITE(textutf16), SUITE(menu_shortcuts), SUITE(menu_literal), SUITE(modernmenu),SUITE(menus_toolbars), SUITE(search_index), SUITE(pasteboard), SUITE(view_layout), SUITE(progress), SUITE(scroll_notifications), SUITE(popover_fit), SUITE(undo), SUITE(localization), SUITE(text_signatures),
    SUITE(modern_search), SUITE(modern_popup), SUITE(modern_open), SUITE(modern_result), SUITE(modern_direction), SUITE(modern_reader), SUITE(menu_key), SUITE(menu_bar_visible), SUITE(win32_popup), SUITE(win32_menus),
    SUITE(tabsfit), SUITE(drag_image), SUITE(toolbarmetrics), SUITE(button_types), SUITE(copying),
    SUITE(app_modal), SUITE(about_rtf), SUITE(win32_about), SUITE(win32_panel), SUITE(save_panel),SUITE(color_panel), SUITE(modern_layout), SUITE(modern_behaviour), SUITE(menu_access_keys), SUITE(menu_alternates), SUITE(animation), SUITE(modern_animation), SUITE(win32_action), SUITE(win32_icon),SUITE(win32_dnd),
    SUITE(win32_appearance), SUITE(win32_dark),SUITE(win32_workspace), SUITE(win32_sidebar), SUITE(win32_combo_box),
    SUITE(win32_toolbar), SUITE(win32_session), SUITE(win32_status), SUITE(win32_sample), SUITE(win32_dll),
};
#define SUITE_COUNT (sizeof(g_suites) / sizeof(g_suites[0]))

/* The index of the suite named by the first `length` characters of `name`, or -1 */
static int find_suite(const char *name, size_t length) {
    for (size_t i = 0; i < SUITE_COUNT; i++) {
        if (strlen(g_suites[i].name) == length && strncmp(g_suites[i].name, name, length) == 0) return (int)i;
    }
    return -1;
}

static void print_suite_names(FILE *out) {
    fprintf(out, "suites:");
    for (size_t i = 0; i < SUITE_COUNT; i++) fprintf(out, " %s", g_suites[i].name);
    fprintf(out, "\n");
}

int main(int argc, char **argv) {
    /* every line at once, so that the output of a crash is complete */
    setvbuf(stdout, NULL, _IONBF, 0);
    _CRModernMenuSetDefaultForTests(NO);
    /* tests/test_foundation.m: one of several processes which save user defaults */
    if (argc > 1 && strncmp(argv[1], "--defaults-scenario=", 20) == 0) {
        @autoreleasepool {
            return run_defaults_scenario(argv[1] + 20);
        }
    }
    /* tests/test_win32_session.m: the application which is told that the session ends */
    if (argc > 1 && strncmp(argv[1], "--session-scenario=", 19) == 0) {
        @autoreleasepool {
            return run_session_scenario(argv[1] + 19);
        }
    }
    /* --suite=a,b runs the named suites only, --only=a,b the tests whose name contains one of the substrings */
    const char *suites = NULL;
    for (int i = 1; i < argc; i++) {
        if (strncmp(argv[i], "--suite=", 8) == 0) {
            suites = argv[i] + 8;
        } else if (strncmp(argv[i], "--only=", 7) == 0) {
            g_tests_only = argv[i] + 7;
        } else {
            fprintf(stderr, "usage: %s [--suite=name,...] [--only=substring,...]\n", argv[0]);
            print_suite_names(stderr);
            return 2;
        }
    }
    char selected[SUITE_COUNT] = {0};
    if (suites) {
        for (const char *p = suites; *p;) {
            size_t length = strcspn(p, ",");
            if (length > 0) {
                int index = find_suite(p, length);
                if (index < 0) {
                    fprintf(stderr, "unknown test suite '%.*s'\n", (int)length, p);
                    print_suite_names(stderr);
                    return 2;
                }
                selected[index] = 1;
            }
            p += length + (p[length] == ',');
        }
    }
    if (g_tests_only && !g_tests_only[strspn(g_tests_only, ",")]) {
        fprintf(stderr, "--only names no test\n");
        return 2;
    }
    guard_against_crashes();
    cr_test_watch_timers();
    /* user defaults are saved by themselves: those of the tests go with the scratch folder, and none are found */
    char config[MAX_PATH + 96];
    snprintf(config, sizeof(config), "%s/config", cr_test_scratch_dir());
    _putenv_s("XDG_CONFIG_HOME", config);
    /* the pixels the tests look at do not depend on the font smoothing of the machine (tests/test_text_smoothing.m) */
    _cr_win32_text_smoothing_override(CR_TEXT_SMOOTH_GRAY);
    cr_test_use_us_layout(); /* whatever the computer's keyboard layout is */
    _CRAnimationsSetWanted(0); /* the menus are open and closed at once; tests/test_modern_animation.m has its own clock */
    TestTime suite_times[SUITE_COUNT];
    size_t suite_count = 0;
    double run_start = wall_ms();
    @autoreleasepool {
        for (size_t i = 0; i < SUITE_COUNT; i++) {
            if (!suites || selected[i]) {
                double wall = wall_ms(), busy = busy_ms();
                g_suite_name = g_suites[i].name;
                g_suites[i].run();
                cr_test_check_leftover_windows(g_suites[i].name);
                TestTime time = { g_suite_name, g_suite_name, wall_ms() - wall, busy_ms() - busy };
                suite_times[suite_count++] = time;
            }
        }
    }
    double run_ms = wall_ms() - run_start;
    write_times();
    if (run_ms > 10000) {
        print_slowest("Slowest suites", suite_times, suite_count, 20);
        print_slowest("Slowest tests", g_times, g_time_count, 20);
        printf("\nAll tests: %.0f s\n", run_ms / 1000);
    }
    if (g_tests_leaked_windows > 0) printf("Windows left visible by tests (counted as failures): %d\n", g_tests_leaked_windows);
    int scoped = suites || g_tests_only;
    printf("\nSummary: %d/%d tests passed%s\n", g_tests_run - g_tests_failed, g_tests_run,
           scoped ? ", scoped (a partial run, not the whole suite)" : "");
    if (g_tests_only && g_tests_run == 0 && g_tests_skipped == 0) {
        fprintf(stderr, "no test name contains any of '%s'\n", g_tests_only);
        return 2;
    }
    return g_tests_failed == 0 ? 0 : 1;
}
