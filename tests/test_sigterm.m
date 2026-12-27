/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * SIGTERM ends the application while a modal loop waits for the user: an alert, an open or save panel, a context
 * menu, a sheet. The program may never call -[NSApplication run] (a program with one alert, like examples/hello-alert,
 * has no other loop): the modal loop itself handles the signal. Each case runs in a process of its own (the
 * termination cannot be undone): the child opens the modal, tells the parent when it is on the screen, the parent
 * sends SIGTERM and the child has to exit with status 0 within 3 seconds. Suite "sigterm" (--suite=sigterm).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#import <AppKit/CRModernMenu.h>
#import "../ApeKitten/AppKit/_CRPopupWindow.h"
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>

/* --- the child --- */

static gboolean g_ready_sent = NO;
static gint64 g_modal_started = 0;
static BOOL g_needs_window = NO;

static gboolean child_timeout_cb(gpointer user_data) {
    (void)user_data;
    fprintf(stderr, "  the scenario did not end\n");
    _exit(1);
}

/* "ready": the modal has been up for a while and, when it is a window, one is mapped */
static gboolean child_ready_cb(gpointer user_data) {
    (void)user_data;
    if (g_ready_sent) return G_SOURCE_REMOVE;
    if (g_get_monotonic_time() - g_modal_started < 600 * 1000) return G_SOURCE_CONTINUE;
    BOOL mapped = !g_needs_window;
    if (!mapped) {
        GList *tops = _cr_gtk_toplevels();
        for (GList *l = tops; l; l = l->next) {
            if (gtk_widget_get_mapped(GTK_WIDGET(l->data))) mapped = YES;
        }
        _cr_gtk_toplevels_free(tops);
    }
    if (!mapped && g_get_monotonic_time() - g_modal_started < 4 * G_USEC_PER_SEC) return G_SOURCE_CONTINUE;
    g_ready_sent = YES;
    printf("ready\n");
    fflush(stdout);
    return G_SOURCE_REMOVE;
}

static void child_start_watch(BOOL needsWindow) {
    g_needs_window = needsWindow;
    g_modal_started = g_get_monotonic_time();
    g_timeout_add(50, child_ready_cb, NULL);
    g_timeout_add_seconds(8, child_timeout_cb, NULL);
}

static void child_pump_ms(int ms) {
    gint64 end = g_get_monotonic_time() + ms * 1000;
    while (g_get_monotonic_time() < end) {
        g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
}

static NSWindow *child_make_window(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 240.0, 120.0)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window makeKeyAndOrderFront:nil];
    return window;
}

static NSAlert *child_make_alert(void) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"SIGTERM test";
    alert.informativeText = @"This alert needs no input.";
    [alert addButtonWithTitle:@"OK"];
    return alert;
}

/* After the modal came back because of the termination: the answer is "none", and the run loop (if any) ends */
static int g_modal_result = INT_MIN;

static void child_run_modal(NSModalResponse (^modal)(void), BOOL expectAbort) {
    child_start_watch(YES);
    NSModalResponse response = modal();
    g_modal_result = (int)response;
    if (expectAbort && response != NSModalResponseAbort && response != NSModalResponseCancel) {
        fprintf(stderr, "  the modal returned %d, not an abort or a cancel\n", (int)response);
        _exit(3);
    }
}

#if CR_GTK == 3
/* A context menu which ApeKitten draws: is it open, once its loop runs? */
static gboolean child_modern_menu_cb(gpointer user_data) {
    (void)user_data;
    if (![_CRPopupSession currentSession]) {
        fprintf(stderr, "  no modern menu is open\n");
        _exit(5);
    }
    return G_SOURCE_REMOVE;
}

static gboolean child_terminate_cb(gpointer user_data) {
    (void)user_data;
    [NSApp terminate:nil];
    return G_SOURCE_REMOVE;
}
#endif

/* Runs a context menu of the window: that of the toolkit, or a modern one */
static void child_run_menu(NSWindow *window, BOOL modern) {
    child_pump_ms(300);
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"Item" action:NULL keyEquivalent:@""];
#if CR_GTK == 3
    if (modern) g_timeout_add(100, child_modern_menu_cb, NULL);
#else
    (void)modern;
#endif
    child_start_watch(NO);
    [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:window.contentView];
}

@interface SigtermChildDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, copy) NSString *scenario;
@property (nonatomic, assign) BOOL willTerminateCalled;
@end

static gboolean child_open_in_run_cb(gpointer user_data) {
    SigtermChildDelegate *self = (__bridge SigtermChildDelegate *)user_data;
    NSString *s = self.scenario;
    if ([s isEqualToString:@"alert-run"]) {
        child_run_modal(^NSModalResponse { return [child_make_alert() runModal]; }, YES);
    } else if ([s isEqualToString:@"open-panel-run"]) {
        child_run_modal(^NSModalResponse { return [[NSOpenPanel openPanel] runModal]; }, YES);
    } else if ([s isEqualToString:@"sheet-run"]) {
        self.window = child_make_window();
        child_start_watch(NO);
        [child_make_alert() beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) { (void)r; }];
    } else if ([s isEqualToString:@"menu-run"]) {
        self.window = child_make_window();
        child_run_menu(self.window, NO);
#if CR_GTK == 3
    } else if ([s isEqualToString:@"modern-menu-run"]) {
        self.window = child_make_window();
        child_run_menu(self.window, YES);
    } else if ([s isEqualToString:@"modern-menu-terminate-run"]) {
        self.window = child_make_window();
        g_timeout_add(1500, child_terminate_cb, NULL); /* (after "ready") */
        child_run_menu(self.window, YES);
#endif
    }
    return G_SOURCE_REMOVE;
}

@implementation SigtermChildDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    g_timeout_add(100, child_open_in_run_cb, (__bridge void *)self);
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;
    return NSTerminateNow;
}
- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    self.willTerminateCalled = YES;
}
@end

/* The case the parent asks for: "-run" ends in the name for a program which runs the application loop. A program
   without it exits from the signal handler (the delegate's -applicationWillTerminate: runs first) and never comes
   back from the modal. */
int run_sigterm_scenario(const char *name) {
    NSApplication *app = [NSApplication sharedApplication];
    NSString *scenario = [NSString stringWithUTF8String:name];
    if ([scenario hasPrefix:@"modern-"]) CRSetModernMenusEnabled(YES);
    if ([scenario hasSuffix:@"-run"]) {
        SigtermChildDelegate *delegate = [[SigtermChildDelegate alloc] init];
        delegate.scenario = scenario;
        app.delegate = delegate;
        g_timeout_add_seconds(10, child_timeout_cb, NULL);
        [app run];
        /* the modal of the case came back with "no answer", the delegate was told */
        if (!delegate.willTerminateCalled) {
            fprintf(stderr, "  -applicationWillTerminate: was not called\n");
            return 4;
        }
        return 0;
    }
    if ([scenario isEqualToString:@"alert"]) {
        child_run_modal(^NSModalResponse { return [child_make_alert() runModal]; }, NO);
    } else if ([scenario isEqualToString:@"open-panel"]) {
        child_run_modal(^NSModalResponse { return [[NSOpenPanel openPanel] runModal]; }, NO);
    } else if ([scenario isEqualToString:@"save-panel"]) {
        child_run_modal(^NSModalResponse { return [[NSSavePanel savePanel] runModal]; }, NO);
    } else if ([scenario isEqualToString:@"menu"]) {
        child_run_menu(child_make_window(), NO);
#if CR_GTK == 3
    } else if ([scenario isEqualToString:@"modern-menu"]) {
        child_run_menu(child_make_window(), YES);
#endif
    } else {
        fprintf(stderr, "  unknown scenario %s\n", name);
        return 2;
    }
    /* without the handler of the signal the program would not get here at all (killed by SIGTERM); a program which
       gets here had its modal ended and returns by itself, as examples/hello-alert does */
    return 0;
}

/* --- the parent --- */

/* Starts the case, waits for "ready", sends SIGTERM (unless the child ends by itself); returns the exit status, or -1:
   killed by a signal or no answer in time (the child is killed then) */
static int run_case(const char *scenario, BOOL term) {
    char *arg = g_strdup_printf("--sigterm-scenario=%s", scenario);
    char *argv[] = { "/proc/self/exe", arg, NULL };
    GPid pid = 0;
    gint outFd = -1;
    GError *error = NULL;
    /* "/proc/self/exe" is resolved by the child */
    gboolean spawned = g_spawn_async_with_pipes(NULL, argv, NULL, G_SPAWN_DO_NOT_REAP_CHILD | G_SPAWN_CHILD_INHERITS_STDIN,
                                                NULL, NULL, &pid, NULL, &outFd, NULL, &error);
    g_free(arg);
    if (!spawned) {
        fprintf(stderr, "  cannot start the child: %s\n", error ? error->message : "?");
        g_clear_error(&error);
        return -1;
    }
    /* wait for the line "ready" (the child's own timeout ends the wait with end of file) */
    char line[64] = { 0 };
    size_t got = 0;
    BOOL ready = NO;
    while (got < sizeof(line) - 1) {
        ssize_t n = read(outFd, line + got, 1);
        if (n <= 0) break;
        got += (size_t)n;
        if (line[got - 1] == '\n') {
            ready = strncmp(line, "ready", 5) == 0;
            break;
        }
    }
    close(outFd);
    if (!ready) {
        kill(pid, SIGKILL);
        int st;
        waitpid(pid, &st, 0);
        g_spawn_close_pid(pid);
        return -1;
    }
    if (term) kill(pid, SIGTERM);
    int status = 0;
    BOOL exited = NO;
    for (int i = 0; i < 300; i++) { /* 3 s */
        pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == pid) { exited = YES; break; }
        usleep(10 * 1000);
    }
    if (!exited) {
        kill(pid, SIGKILL);
        waitpid(pid, &status, 0);
        g_spawn_close_pid(pid);
        return -1;
    }
    g_spawn_close_pid(pid);
    return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

static int run_case_and_term(const char *scenario) { return run_case(scenario, YES); }

#if CR_GTK == 3
static void test_sigterm_ends_program_with_modern_context_menu_without_run_loop(void) {
    ASSERT_EQ(run_case_and_term("modern-menu"), 0);
}

static void test_sigterm_ends_program_with_modern_context_menu_in_run_loop(void) {
    ASSERT_EQ(run_case_and_term("modern-menu-run"), 0);
}

static void test_terminate_ends_program_with_modern_context_menu(void) {
    ASSERT_EQ(run_case("modern-menu-terminate-run", NO), 0);
}
#endif

static void test_sigterm_ends_program_with_alert_without_run_loop(void) {
    ASSERT_EQ(run_case_and_term("alert"), 0);
}

static void test_sigterm_ends_program_with_alert_in_run_loop(void) {
    ASSERT_EQ(run_case_and_term("alert-run"), 0);
}

static void test_sigterm_ends_program_with_open_panel_without_run_loop(void) {
    ASSERT_EQ(run_case_and_term("open-panel"), 0);
}

static void test_sigterm_ends_program_with_open_panel_in_run_loop(void) {
    ASSERT_EQ(run_case_and_term("open-panel-run"), 0);
}

static void test_sigterm_ends_program_with_save_panel_without_run_loop(void) {
    ASSERT_EQ(run_case_and_term("save-panel"), 0);
}

static void test_sigterm_ends_program_with_context_menu_without_run_loop(void) {
    ASSERT_EQ(run_case_and_term("menu"), 0);
}

static void test_sigterm_ends_program_with_context_menu_in_run_loop(void) {
    ASSERT_EQ(run_case_and_term("menu-run"), 0);
}

static void test_sigterm_ends_program_with_sheet_in_run_loop(void) {
    ASSERT_EQ(run_case_and_term("sheet-run"), 0);
}

/* --- an alert which is closed as usual, without a signal: the nested loop and the signal sources of the modal
   come and go 50 times without a warning of GLib or GTK --- */

static gboolean close_alert_cb(gpointer user_data) {
    int *closed = (int *)user_data;
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l; l = l->next) {
        if (gtk_widget_get_mapped(GTK_WIDGET(l->data)) && g_object_get_data(G_OBJECT(l->data), "apekitten-alert-state")) {
            g_signal_emit_by_name(gtk_window_get_default_widget(GTK_WINDOW(l->data)), "clicked");
            (*closed)++;
            _cr_gtk_toplevels_free(tops);
            return G_SOURCE_REMOVE;
        }
    }
    _cr_gtk_toplevels_free(tops);
    return G_SOURCE_CONTINUE;
}

static void test_alert_closed_as_usual_50_times_leaves_no_criticals(void) {
    [NSApplication sharedApplication];
    cr_test_count_messages((GLogLevelFlags)(G_LOG_LEVEL_CRITICAL | G_LOG_LEVEL_WARNING));
    int closed = 0;
    int bad = 0;
    for (int i = 0; i < 50; i++) {
        NSAlert *alert = child_make_alert();
        int before = closed;
        guint t = g_timeout_add(20, close_alert_cb, &closed);
        NSModalResponse r = [alert runModal];
        if (closed == before) g_source_remove(t); /* otherwise the callback has removed itself */
        if (r != NSAlertFirstButtonReturn) bad++;
    }
    int messages = cr_test_counted_messages();
    ASSERT_EQ(closed, 50);
    ASSERT_EQ(bad, 0);
    ASSERT_EQ(messages, 0);
}

void run_sigterm_tests(void) {
    RUN_TEST(test_alert_closed_as_usual_50_times_leaves_no_criticals);
    RUN_TEST(test_sigterm_ends_program_with_alert_without_run_loop);
    RUN_TEST(test_sigterm_ends_program_with_alert_in_run_loop);
    RUN_TEST(test_sigterm_ends_program_with_open_panel_without_run_loop);
    RUN_TEST(test_sigterm_ends_program_with_open_panel_in_run_loop);
    RUN_TEST(test_sigterm_ends_program_with_save_panel_without_run_loop);
    RUN_TEST(test_sigterm_ends_program_with_context_menu_without_run_loop);
    RUN_TEST(test_sigterm_ends_program_with_context_menu_in_run_loop);
    RUN_TEST(test_sigterm_ends_program_with_sheet_in_run_loop);
#if CR_GTK == 3
    RUN_TEST(test_sigterm_ends_program_with_modern_context_menu_without_run_loop);
    RUN_TEST(test_sigterm_ends_program_with_modern_context_menu_in_run_loop);
    RUN_TEST(test_terminate_ends_program_with_modern_context_menu);
#endif
}
