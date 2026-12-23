/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The end of the user's session (WM_QUERYENDSESSION, WM_ENDSESSION). The application is this program, started as a process
 * of its own (--session-scenario=NAME), which gets the messages in the way the system sends them. As the system may do, the
 * test ends it as soon as WM_ENDSESSION is answered, and looks at what is in its files then.
 */
#ifdef _WIN32

#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include <process.h>
#include <stdlib.h>
#include <windows.h>

/* --- The application --- */

@interface SessionDelegate : NSObject <NSApplicationDelegate> {
@public
    NSString *_scenario;
    NSWindow *_window, *_second;
}
@end

@implementation SessionDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskResizable;
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(60, 60, 200, 100) styleMask:style
                                            backing:NSBackingStoreBuffered defer:NO];
    [_window makeKeyAndOrderFront:nil];
    _second = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 60, 200, 100) styleMask:style
                                            backing:NSBackingStoreBuffered defer:NO];
    [_second makeKeyAndOrderFront:nil];
    /* (its place is saved when it goes away, or at the end) */
    _window.frameAutosaveName = @"Session";
    [_window setFrame:NSMakeRect(80, 90, 260, 170) display:YES];
    if ([_scenario isEqualToString:@"alert-open"]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
    }
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;
    if ([_scenario isEqualToString:@"cancel"]) return NSTerminateCancel;
    if ([_scenario isEqualToString:@"never"]) return NSTerminateLater;
    if ([_scenario hasPrefix:@"alert"]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Quit?";
        [alert addButtonWithTitle:@"No"];
        [alert addButtonWithTitle:@"Yes"];
        return [alert runModal] == NSAlertSecondButtonReturn ? NSTerminateNow : NSTerminateCancel;
    }
    if ([_scenario isEqualToString:@"later"]) {
        /* as a program does which has a thread of its own to end first */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_global_queue(0, 0), ^{
            dispatch_sync(dispatch_get_main_queue(), ^{ [NSApp replyToApplicationShouldTerminate:YES]; });
        });
        return NSTerminateLater;
    }
    return NSTerminateNow;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setInteger:[defaults integerForKey:@"ended"] + 1 forKey:@"ended"];
    [_second close];
}

@end

int run_session_scenario(const char *name) {
    SessionDelegate *delegate = [[SessionDelegate alloc] init];
    delegate->_scenario = @(name);
    [NSApplication sharedApplication].delegate = delegate;
    [NSApp run];
    return 0;
}

/* --- What the system does --- */

typedef struct {
    DWORD process;
    const WCHAR *className;
    HWND windows[8];
    int count;
} SessionWindows;

static WINBOOL CALLBACK session_window(HWND hwnd, LPARAM lparam) {
    SessionWindows *found = (SessionWindows *)lparam;
    DWORD process = 0;
    WCHAR name[32] = { 0 };
    GetWindowThreadProcessId(hwnd, &process);
    GetClassNameW(hwnd, name, 32);
    if (process == found->process && IsWindowVisible(hwnd) && wcscmp(name, found->className) == 0 && found->count < 8) {
        found->windows[found->count++] = hwnd;
    }
    return TRUE;
}

typedef struct {
    int windows;        /* found, at least the two of the application */
    BOOL agreed;        /* every window answered WM_QUERYENDSESSION with TRUE */
    BOOL answered;      /* and WM_ENDSESSION in time */
    BOOL survived;      /* a cancelled end: the program was there half a second later, and nothing was told to it */
    BOOL endedByItself; /* with 0; only looked at when it is not ended here */
    ULONGLONG took;     /* milliseconds, from WM_ENDSESSION to the last answer */
    int ended;          /* how often -applicationWillTerminate: was noted in the file */
    int width, height;  /* of the window, with its place in the file */
} SessionResult;

static NSString *session_folder(void) {
    return [NSString stringWithFormat:@"%s/session", cr_test_scratch_dir()];
}

static NSDictionary *session_defaults(void) {
    NSString *path = [session_folder() stringByAppendingPathComponent:@"apekitten/defaults.json"];
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}

static void session_send(SessionWindows *found, UINT message, WPARAM wparam, BOOL *all) {
    *all = YES;
    for (int i = 0; i < found->count; i++) {
        if (!IsWindow(found->windows[i])) continue; /* (closed at the end which an earlier window was told of) */
        DWORD_PTR result = 0;
        LRESULT sent = SendMessageTimeoutW(found->windows[i], message, wparam, (LPARAM)ENDSESSION_LOGOFF, SMTO_NORMAL, 10000,
                                           &result);
        if (!sent && IsWindow(found->windows[i])) *all = NO;
        if (message == WM_QUERYENDSESSION && !result) *all = NO;
    }
}

static SessionResult session_run(const char *scenario, BOOL cancelFirst, BOOL endAtOnce) {
    SessionResult r = { 0 };
    WCHAR program[MAX_PATH], command[MAX_PATH + 64];
    GetModuleFileNameW(NULL, program, MAX_PATH);
    _snwprintf(command, MAX_PATH + 64, L"\"%ls\" --session-scenario=%hs", program, scenario);
    [[NSFileManager defaultManager] removeItemAtPath:session_folder() error:NULL];

    char before[MAX_PATH + 96];
    snprintf(before, sizeof(before), "%s", getenv("XDG_CONFIG_HOME") ?: "");
    _putenv_s("XDG_CONFIG_HOME", session_folder().UTF8String);
    STARTUPINFOW startup = { .cb = sizeof(startup) };
    PROCESS_INFORMATION process = { 0 };
    WINBOOL started = CreateProcessW(program, command, NULL, NULL, FALSE, 0, NULL, NULL, &startup, &process);
    _putenv_s("XDG_CONFIG_HOME", before);
    if (!started) return r;

    SessionWindows found = { process.dwProcessId, L"ApeKittenWindow", { 0 }, 0 };
    for (int i = 0; i < 100 && found.count < 2; i++) {
        Sleep(100);
        found.count = 0;
        EnumWindows(session_window, (LPARAM)&found);
    }
    r.windows = found.count;
    if (strcmp(scenario, "alert-open") == 0) {
        SessionWindows alert = { process.dwProcessId, L"#32770", { 0 }, 0 };
        for (int i = 0; i < 100 && alert.count < 1; i++) {
            Sleep(100);
            EnumWindows(session_window, (LPARAM)&alert);
        }
        if (!alert.count) r.windows = 0;
    }
    Sleep(300);
    if (cancelFirst) {
        BOOL all;
        session_send(&found, WM_QUERYENDSESSION, 0, &all);
        session_send(&found, WM_ENDSESSION, FALSE, &all);
        r.survived = all && WaitForSingleObject(process.hProcess, 500) == WAIT_TIMEOUT && IsWindow(found.windows[0]) &&
                     session_defaults()[@"ended"] == nil;
    }
    session_send(&found, WM_QUERYENDSESSION, 0, &r.agreed);
    ULONGLONG since = GetTickCount64();
    session_send(&found, WM_ENDSESSION, TRUE, &r.answered);
    r.took = GetTickCount64() - since;
    if (!endAtOnce && WaitForSingleObject(process.hProcess, 5000) == WAIT_OBJECT_0) {
        DWORD code = 1;
        GetExitCodeProcess(process.hProcess, &code);
        r.endedByItself = code == 0;
    }
    TerminateProcess(process.hProcess, 3); /* the process started here */
    WaitForSingleObject(process.hProcess, 5000);
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    NSDictionary *defaults = session_defaults();
    r.ended = [defaults[@"ended"] intValue];
    for (NSString *key in defaults) {
        if (![key hasSuffix:@"Session"]) continue;
        NSArray<NSNumber *> *frame = defaults[key]; /* (left, top, width, height) */
        if (frame.count != 4) continue;
        r.width = frame[2].intValue;
        r.height = frame[3].intValue;
    }
    return r;
}

/* --- Tests --- */

#define ASSERT_SAVED(r) do { \
    ASSERT_TRUE((r).windows >= 2); \
    ASSERT_TRUE((r).agreed && (r).answered); \
    ASSERT_EQ((r).ended, 1); \
    ASSERT_EQ((r).width, 260); \
    ASSERT_EQ((r).height, 170); \
} while (0)

static void test_session_end_is_saved_before_the_answer(void) {
    SessionResult r = session_run("now", NO, YES);
    ASSERT_SAVED(r);
}

/* The delegate answers later, from the main queue: the answer to the system waits for it */
static void test_session_end_waits_for_the_later_reply(void) {
    SessionResult r = session_run("later", NO, YES);
    ASSERT_SAVED(r);
    ASSERT_TRUE(r.took >= 250 && r.took < 3500);
}

/* A program which the system does not end ends by itself */
static void test_session_end_ends_the_program(void) {
    SessionResult r = session_run("later", NO, NO);
    ASSERT_SAVED(r);
    ASSERT_TRUE(r.endedByItself);
}

/* No answer, a "no", and a question which nobody can answer: the session ends all the same */
static void test_session_end_without_an_answer(void) {
    SessionResult r = session_run("never", NO, YES);
    ASSERT_SAVED(r);
    ASSERT_TRUE(r.took < 5000);
    r = session_run("cancel", NO, YES);
    ASSERT_SAVED(r);
    ASSERT_TRUE(r.took < 3500);
    r = session_run("alert", NO, YES);
    ASSERT_SAVED(r);
    ASSERT_TRUE(r.took < 3500);
    /* the question is on the screen already */
    r = session_run("alert-open", NO, YES);
    ASSERT_SAVED(r);
    ASSERT_TRUE(r.took < 3500);
}

/* Another program refused: this one goes on, and a later end is handled as the first */
static void test_session_end_which_is_cancelled(void) {
    SessionResult r = session_run("later", YES, YES);
    ASSERT_TRUE(r.survived);
    ASSERT_SAVED(r);
}

void run_win32_session_tests(void) {
    RUN_TEST(test_session_end_is_saved_before_the_answer);
    RUN_TEST(test_session_end_waits_for_the_later_reply);
    RUN_TEST(test_session_end_ends_the_program);
    RUN_TEST(test_session_end_without_an_answer);
    RUN_TEST(test_session_end_which_is_cancelled);
}

#endif /* _WIN32 */
