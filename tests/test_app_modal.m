/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * -[NSApplication windows], the screen coordinates of windows, their frame on the screen and NSScreen, -[NSWindow center]
 * and modal sessions (-runModalForWindow:). Suite "appmodal" (--suite=appmodal), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CREvents.h"
#import "../ApeKitten/AppKit/_CRMenus.h"
#import "../ApeKitten/AppKit/backend/_crb_alert.h"
#include <float.h>
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#include "win32/quiet_pump.h"
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#include "gtk_test_helpers.h"
#include <dlfcn.h>
#include <stdlib.h>
#endif

@interface NSWindow (CRModalTest)
- (BOOL)_isBlockedByModal;
@end

static void pump(void) {
#ifdef _WIN32
    cr_test_pump_until_quiet(50);
#else
    cr_test_pump_steps_until_quiet(60, 1000);
#endif
}

/* The same for the whole time: a timer becomes overdue meanwhile, or the time is a limit */
static void pump_for_a_while(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(50);
#else
    cr_test_pump_steps(60, 1000);
#endif
}

@interface CRModalTestView : NSView {
@public
    int keys;
    int actions;
}
@end

@implementation CRModalTestView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    (void)event;
    keys++;
}
- (void)modalTestAction:(id)sender {
    (void)sender;
    actions++;
}
@end

/* The target of a menu item which is not in a window */
@interface CRModalTestTarget : NSObject {
@public
    int actions;
    BOOL worksWhenModal;
}
@end

@implementation CRModalTestTarget
- (void)modalTestAction:(id)sender {
    (void)sender;
    actions++;
}
- (BOOL)worksWhenModal { return worksWhenModal; }
@end

static NSWindow *new_window(int width, int height) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = [[CRModalTestView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    return window;
}

static NSWindow *show_window(int width, int height) {
    NSWindow *window = new_window(width, height);
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:window.contentView];
    pump();
    return window;
}

/* Runs the block from the event loop, later. With the toolkit's timers: the main dispatch queue is not re-entrant (as on
   macOS), so a block on it which starts a session would hold back those which are to run inside the session. */
#ifdef _WIN32
static NSMutableDictionary<NSNumber *, void (^)(void)> *g_timers;

static void CALLBACK timer_fired(HWND hwnd, UINT message, UINT_PTR timer, DWORD time) {
    (void)hwnd;
    (void)message;
    (void)time;
    KillTimer(NULL, timer);
    void (^block)(void) = g_timers[@((unsigned long long)timer)];
    [g_timers removeObjectForKey:@((unsigned long long)timer)];
    if (block) block();
}

static void after(double seconds, void (^block)(void)) {
    if (!g_timers) g_timers = [NSMutableDictionary dictionary];
    UINT_PTR timer = SetTimer(NULL, 0, (UINT)(seconds * 1000), timer_fired);
    g_timers[@((unsigned long long)timer)] = [block copy];
}
#else
static gboolean timer_fired(gpointer data) {
    void (^block)(void) = (__bridge_transfer void (^)(void))data;
    block();
    return G_SOURCE_REMOVE;
}

static void after(double seconds, void (^block)(void)) {
    g_timeout_add((guint)(seconds * 1000), timer_fired, (__bridge_retained void *)[block copy]);
}
#endif

static BOOL blocked(NSWindow *window) {
    return [window respondsToSelector:@selector(_isBlockedByModal)] && [window _isBlockedByModal];
}

/* Runs a session for the window, with the block run inside it; a session which the block did not end is aborted */
static NSInteger run_modal(NSWindow *window, void (^inside)(void)) {
    __block BOOL over = NO;
    after(0.2, inside);
    after(5.0, ^{
        if (!over) [NSApp abortModal];
    });
    NSInteger result = [NSApp runModalForWindow:window];
    over = YES;
    return result;
}

/* Whether press_key can: GTK 4 has no way to make an event, there the X server is asked to (xdotool) */
static BOOL can_press_keys(void) {
#if !defined(_WIN32) && CR_GTK == 4
    return strcmp(G_OBJECT_TYPE_NAME(gdk_display_get_default()), "GdkX11Display") == 0 &&
           system("command -v xdotool >/dev/null") == 0;
#else
    return YES;
#endif
}

/* A key press the way the system would deliver it to the window */
static void press_key(NSWindow *window) {
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(window);
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW('A', MAPVK_VK_TO_VSC) << 16);
    PostMessageW(hwnd, WM_KEYDOWN, 'A', lparam);
    PostMessageW(hwnd, WM_KEYUP, 'A', lparam | (LPARAM)0xC0000000);
    pump();
#elif CR_GTK == 3
    GtkWidget *top = _cr_window_peer_widget([window _windowPeer]);
    for (int type = 0; type < 2; type++) {
        GdkEvent *event = gdk_event_new(type ? GDK_KEY_RELEASE : GDK_KEY_PRESS);
        event->key.window = g_object_ref(gtk_widget_get_window(top));
        event->key.keyval = GDK_KEY_a;
        event->key.send_event = TRUE;
        gdk_event_set_device(event, gdk_seat_get_keyboard(gdk_display_get_default_seat(gdk_display_get_default())));
        gdk_event_put(event);
        gdk_event_free(event);
    }
    pump();
#else
    if (!can_press_keys()) return;
    unsigned long (*xid)(GdkSurface *) =
        (unsigned long (*)(GdkSurface *))dlsym(RTLD_DEFAULT, "gdk_x11_surface_get_xid");
    GtkWidget *top = _cr_window_peer_widget([window _windowPeer]);
    char command[128];
    snprintf(command, sizeof(command), "xdotool windowfocus --sync %lu key a",
             xid(gtk_native_get_surface(GTK_NATIVE(top))));
    pump();
    if (system(command) != 0) fprintf(stderr, "  xdotool failed\n");
    pump();
#endif
}

/* --- Escape in an alert --- */

/* The window of the alert which is open: a dialog of the toolkit, or a sheet; NULL if there is none */
static void *open_alert(void) {
#ifdef _WIN32
    return _cr_win32_alert_window();
#else
    GtkWidget *found = NULL;
    GList *toplevels = _cr_gtk_toplevels();
    for (GList *l = toplevels; l && !found; l = l->next) {
        if (g_object_get_data(G_OBJECT(l->data), "apekitten-alert-primary") && gtk_widget_get_visible(l->data)) {
            found = l->data;
        }
    }
    _cr_gtk_toplevels_free(toplevels);
    return found;
#endif
}

static void press_escape_in_alert(void) {
    void *alert = open_alert();
    if (!alert) return;
#ifdef _WIN32
    /* a task dialog takes Escape as its close button; the key itself does nothing in the task dialog of Wine */
    PostMessageW(alert, WM_CLOSE, 0, 0);
#elif CR_GTK == 3
    GdkEvent *event = gdk_event_new(GDK_KEY_PRESS);
    event->key.window = g_object_ref(gtk_widget_get_window(alert));
    event->key.keyval = GDK_KEY_Escape;
    event->key.send_event = TRUE;
    gdk_event_set_device(event, gdk_seat_get_keyboard(gdk_display_get_default_seat(gdk_display_get_default())));
    gdk_event_put(event);
    gdk_event_free(event);
#else
    unsigned long (*xid)(GdkSurface *) =
        (unsigned long (*)(GdkSurface *))dlsym(RTLD_DEFAULT, "gdk_x11_surface_get_xid");
    char command[128];
    snprintf(command, sizeof(command), "xdotool windowfocus --sync %lu key Escape",
             xid(gtk_native_get_surface(GTK_NATIVE(alert))));
    if (system(command) != 0) fprintf(stderr, "  xdotool failed\n");
#endif
}

static void press_first_button_of_alert(void) {
    void *alert = open_alert();
    if (!alert) return;
#ifdef _WIN32
    PostMessageW(alert, WM_USER + 102 /* TDM_CLICK_BUTTON */, 100, 0);
#else
    g_signal_emit_by_name(gtk_window_get_default_widget(GTK_WINDOW(alert)), "clicked");
#endif
}

/* Whether the alert is on the screen, where a key press can reach it */
static BOOL alert_is_shown(void) {
    void *alert = open_alert();
#ifdef _WIN32
    return alert && IsWindowVisible(alert);
#else
    if (!alert || !gtk_widget_get_mapped(alert)) return NO;
#if CR_GTK == 4
    return gdk_surface_get_mapped(gtk_native_get_surface(GTK_NATIVE(alert)));
#else
    return YES;
#endif
#endif
}

/* Something is done to an alert once it is on the screen. `answers`: it is expected to go away then, which is waited
   for; else it is expected to stay, and is looked at after a moment. One which has stayed gets its first button
   pressed, so that every alert ends. */
@interface CRAlertProbe : NSObject {
@public
    void (^act)(void);
    BOOL answers;
    BOOL stayed; /* it was still there afterwards */
    BOOL over;
    NSDate *shown, *acted;
}
@end

@implementation CRAlertProbe
- (void)step {
    if (!acted) {
        if (!shown && alert_is_shown()) shown = [NSDate date];
        if (shown && -shown.timeIntervalSinceNow > 0.1) { /* (the toolkit has settled the focus) */
            act();
            acted = [NSDate date];
        }
    } else if (!open_alert()) {
        over = YES;
    } else if (-acted.timeIntervalSinceNow > (answers ? 5.0 : 0.3)) {
        stayed = YES;
        over = YES;
        press_first_button_of_alert();
    }
    if (!over) after(0.01, ^{ [self step]; });
}
@end

static BOOL pump_until(BOOL (^done)(void));

/* Shows the alert, as a sheet of the parent or on its own, does `act` to it and returns its answer */
static NSModalResponse answer_of_alert(NSAlert *alert, NSWindow *sheetParent, BOOL answers, BOOL *stayed, void (^act)(void)) {
    CRAlertProbe *probe = [[CRAlertProbe alloc] init];
    probe->act = [act copy];
    probe->answers = answers;
    __block NSModalResponse code = 0;
    after(0.01, ^{ [probe step]; });
    if (sheetParent) {
        [alert beginSheetModalForWindow:sheetParent completionHandler:^(NSModalResponse response) { code = response; }];
        pump_until(^BOOL { return code != 0 && probe->over; });
    } else {
        code = [alert runModal];
        pump_until(^BOOL { return probe->over; });
    }
    pump();
    *stayed = probe->stayed;
    return code;
}

#ifndef _WIN32
/* The test program once more, which cannot open the display: nothing with a view can be made there, and a program has to
   know it before it tries */
static void test_program_without_a_display_is_told(void) {
    if (getenv("CR_TEST_NO_DISPLAY")) {
        ASSERT_TRUE(![NSApplication sharedApplication].crHasDisplay);
        return;
    }
    ASSERT_TRUE([NSApplication sharedApplication].crHasDisplay);
    char *argv[] = { "/proc/self/exe", "--suite=appmodal", "--only=test_program_without_a_display_is_told", NULL };
    char *self = g_file_read_link("/proc/self/exe", NULL);
    argv[0] = self;
    char **env = g_get_environ();
    env = g_environ_setenv(env, "CR_TEST_NO_DISPLAY", "1", TRUE);
    env = g_environ_setenv(env, "DISPLAY", ":9999", TRUE);
    env = g_environ_unsetenv(env, "WAYLAND_DISPLAY");
    env = g_environ_setenv(env, "GDK_BACKEND", "x11", TRUE);
    char *output = NULL;
    int status = -1;
    gboolean started = g_spawn_sync(NULL, argv, env, G_SPAWN_DEFAULT, NULL, NULL, &output, NULL, &status, NULL);
    ASSERT_TRUE(started);
    ASSERT_EQ(status, 0);
    ASSERT_TRUE(output && strstr(output, "[PASS] test_program_without_a_display_is_told"));
    g_free(output);
    g_strfreev(env);
    g_free(self);
}
#endif

/* As measured on macOS: only a button "Cancel" answers Escape, the one button of an alert does not */
static void test_escape_in_an_alert(void) {
    if (!can_press_keys()) return;
    [NSApplication sharedApplication];
    NSArray<NSArray<NSString *> *> *sets = @[ @[], @[ @"OK" ], @[ @"Yes", @"No" ], @[ @"Cancel" ], @[ @"OK", @"Cancel" ] ];
    const NSModalResponse answers[] = { 0, 0, 0, NSAlertFirstButtonReturn, NSAlertSecondButtonReturn };
    NSWindow *parent = show_window(300, 220);
    for (NSUInteger i = 0; i < sets.count; i++) {
        for (int sheet = 0; sheet < 2; sheet++) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = @"Escape";
            for (NSString *title in sets[i]) [alert addButtonWithTitle:title];
            BOOL stayed = NO;
            NSModalResponse code = answer_of_alert(alert, sheet ? parent : nil, answers[i] != 0, &stayed, ^{
                press_escape_in_alert();
            });
            ASSERT_EQ(stayed, answers[i] == 0);
            ASSERT_EQ(code, answers[i] ? answers[i] : NSAlertFirstButtonReturn);
        }
    }
    [parent close];
    pump();
}

/* Whether the window has taken the keys. GTK: whether it asks the window manager for them, there is none in the tests. */
static BOOL took_the_keys(NSWindow *window) {
#ifdef _WIN32
    return GetActiveWindow() == _cr_win32_window_hwnd(window);
#elif CR_GTK == 3
    return gtk_window_get_focus_on_map(GTK_WINDOW(_cr_window_peer_widget([window _windowPeer])));
#else
    return window.isKeyWindow;
#endif
}

/* A window which is made key while an alert or a modal session of another window runs (a log which opens by itself) is
   shown, but the keys stay where the user has to answer. Without them it takes the keys. */
static void test_window_shown_during_an_alert_leaves_it_the_keys(void) {
#if !defined(_WIN32) && CR_GTK == 4
    SKIP_TEST("GTK 4 does not tell whether a window asks for the keys, and there is no window manager");
#endif
    [NSApplication sharedApplication];
    NSWindow *parent = show_window(300, 220);
    NSWindow *log = new_window(200, 100);
    __block BOOL shown = NO, key = YES, nestedKey = NO;
    BOOL stayed = NO;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Question";
    [alert addButtonWithTitle:@"OK"];
    answer_of_alert(alert, nil, NO, &stayed, ^{
        [log makeKeyAndOrderFront:nil];
        pump();
        shown = log.isVisible;
        key = took_the_keys(log);
    });
    ASSERT_TRUE(shown);
    ASSERT_TRUE(!key);
    ASSERT_TRUE(stayed);
    [log close];
    pump();

    /* a modal session of another window; its own window takes them */
    NSWindow *window = new_window(240, 120);
    shown = NO;
    key = YES;
    run_modal(window, ^{
        nestedKey = took_the_keys(window);
        [log makeKeyAndOrderFront:nil];
        pump();
        shown = log.isVisible;
        key = took_the_keys(log);
        [NSApp stopModal];
    });
    ASSERT_TRUE(nestedKey);
    ASSERT_TRUE(shown);
    ASSERT_TRUE(!key);
    [log close];
    [window close];
    pump();

    [log makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(took_the_keys(log));
    [log close];
    [parent close];
    pump();
}

/* A close which comes from outside: the window manager, Alt+F4, the task bar */
static void close_alert_from_outside(void) {
    void *alert = open_alert();
    if (!alert) return;
#ifdef _WIN32
    PostMessageW(alert, WM_SYSCOMMAND, SC_CLOSE, 0);
#else
    gtk_window_close(GTK_WINDOW(alert));
#endif
}

/* Whether the alert which is open offers a close button */
static BOOL alert_has_close_button(void) {
    void *alert = open_alert();
#ifdef _WIN32
    return alert && (GetWindowLongPtrW(alert, GWL_STYLE) & WS_SYSMENU) != 0;
#else
    return alert && gtk_window_get_deletable(GTK_WINDOW(alert));
#endif
}

/* 2: the window has a close button, 1: it has one which is disabled, 0: it has none */
static int close_button_state(NSWindow *window) {
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(window);
    if (!(GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_SYSMENU)) return 0;
    return GetMenuState(GetSystemMenu(hwnd, FALSE), SC_CLOSE, MF_BYCOMMAND) & (MF_GRAYED | MF_DISABLED) ? 1 : 2;
#else
    return gtk_window_get_deletable(GTK_WINDOW(_cr_window_peer_widget([window _windowPeer]))) ? 2 : 0;
#endif
}

static void close_window_from_outside(NSWindow *window) {
#ifdef _WIN32
    PostMessageW(_cr_win32_window_hwnd(window), WM_CLOSE, 0, 0);
#else
    gtk_window_close(GTK_WINDOW(_cr_window_peer_widget([window _windowPeer])));
#endif
    pump();
}

@interface NSWindow (CRModalTestValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

/* As measured on macOS: a window without NSWindowStyleMaskClosable has no close button (a disabled one beside others),
   and nothing closes it but the program; the style can be changed */
static void test_window_which_is_not_closable(void) {
    const NSWindowStyleMask masks[] = { NSWindowStyleMaskTitled,
                                        NSWindowStyleMaskTitled | NSWindowStyleMaskMiniaturizable,
                                        NSWindowStyleMaskTitled | NSWindowStyleMaskResizable };
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@""];
    for (int i = 0; i < 3; i++) {
#ifdef _WIN32
        const int without = i == 0 ? 0 : 1;
#else
        const int without = 0;
#endif
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                       styleMask:masks[i]
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        window.releasedWhenClosed = NO;
        NSRect frame = window.frame;
        [window makeKeyAndOrderFront:nil];
        pump();
        ASSERT_EQ(close_button_state(window), without);
        ASSERT_TRUE(![window validateMenuItem:item]);
        [window performClose:nil];
        close_window_from_outside(window);
        ASSERT_TRUE(window.isVisible);

        window.styleMask |= NSWindowStyleMaskClosable;
        ASSERT_EQ(close_button_state(window), 2);
        ASSERT_TRUE([window validateMenuItem:item]);
        window.styleMask = masks[i];
        ASSERT_EQ(close_button_state(window), without);
        window.styleMask |= NSWindowStyleMaskClosable;
        ASSERT_TRUE(NSEqualSizes(window.frame.size, frame.size));
        close_window_from_outside(window);
        ASSERT_TRUE(!window.isVisible);
    }

    /* as a sheet it has none either; a close which comes all the same presses its Cancel button */
    NSWindow *parent = show_window(300, 220);
    NSWindow *sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    sheet.releasedWhenClosed = NO;
    __block NSModalResponse code = 0;
    [parent beginSheet:sheet completionHandler:^(NSModalResponse returnCode) { code = returnCode; }];
    pump();
    ASSERT_EQ(close_button_state(sheet), 0);
    close_window_from_outside(sheet);
    ASSERT_TRUE(!sheet.isVisible);
    ASSERT_EQ(code, NSModalResponseCancel);
    [parent close];
    pump();
}

/* An alert has no close button. A close which comes all the same is Escape: it answers Cancel, or nothing: a question
   with the buttons No and Yes is never answered by it. */
static void test_closing_an_alert_is_escape(void) {
    [NSApplication sharedApplication];
    NSArray<NSArray<NSString *> *> *sets = @[ @[], @[ @"OK" ], @[ @"No", @"Yes" ], @[ @"Yes", @"No", @"Cancel" ] ];
    const NSModalResponse answers[] = { 0, 0, 0, NSAlertThirdButtonReturn };
    NSWindow *parent = show_window(300, 220);
    for (NSUInteger i = 0; i < sets.count; i++) {
        for (int sheet = 0; sheet < 2; sheet++) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = @"Close";
            for (NSString *title in sets[i]) [alert addButtonWithTitle:title];
            BOOL stayed = NO;
            __block BOOL closable = YES;
            NSModalResponse code = answer_of_alert(alert, sheet ? parent : nil, answers[i] != 0, &stayed, ^{
                closable = alert_has_close_button();
                close_alert_from_outside();
            });
            ASSERT_EQ(code, answers[i] ? answers[i] : NSAlertFirstButtonReturn);
            ASSERT_EQ(stayed, answers[i] == 0);
            ASSERT_TRUE(!closable);
        }
    }
    [parent close];
    pump();
}

@interface NSAlert (CRModalTest)
- (_CRAlertSpec *)_spec;
@end

/* The buttons as the program sees them; Escape as a key equivalent which the program gives or takes away (all measured on
   macOS) */
static void test_alert_buttons_and_their_escape(void) {
    [NSApplication sharedApplication];
    NSAlert *alert = [[NSAlert alloc] init];
    ASSERT_EQ(alert.buttons.count, 0);
    NSButton *no = [alert addButtonWithTitle:@"No"];
    NSButton *yes = [alert addButtonWithTitle:@"Yes"];
    NSButton *cancel = [alert addButtonWithTitle:@"Cancel"];
    ASSERT_EQ(alert.buttons.count, 3);
    ASSERT_TRUE(alert.buttons[1] == yes);
    ASSERT_STR_EQ([yes.title UTF8String], "Yes");
    ASSERT_STR_EQ([no.keyEquivalent UTF8String], "\r");
    ASSERT_STR_EQ([yes.keyEquivalent UTF8String], "");
    ASSERT_STR_EQ([cancel.keyEquivalent UTF8String], "\033");
    ASSERT_EQ(yes.tag, NSAlertSecondButtonReturn);

    /* an alert which cannot be shown answers what Escape does or its only button, and never picks one of several */
    ASSERT_EQ([alert _spec].notShownResponse, NSAlertThirdButtonReturn);
    cancel.keyEquivalent = @"";
    ASSERT_EQ([alert _spec].notShownResponse, NSModalResponseAbort);
    ASSERT_EQ([[[NSAlert alloc] init] _spec].notShownResponse, NSAlertFirstButtonReturn);

    if (!can_press_keys()) return;
    NSWindow *parent = show_window(300, 220);
    for (int sheet = 0; sheet < 2; sheet++) {
        for (int given = 0; given < 2; given++) { /* Escape taken from Cancel, given to No */
            alert = [[NSAlert alloc] init];
            alert.messageText = @"Escape";
            [alert addButtonWithTitle:@"Yes"];
            NSButton *second = [alert addButtonWithTitle:given ? @"No" : @"Cancel"];
            second.keyEquivalent = given ? @"\033" : @"";
            BOOL stayed = NO;
            NSModalResponse code = answer_of_alert(alert, sheet ? parent : nil, given, &stayed, ^{
                press_escape_in_alert();
            });
            ASSERT_EQ(code, given ? NSAlertSecondButtonReturn : NSAlertFirstButtonReturn);
            ASSERT_EQ(stayed, !given);
        }
    }
    [parent close];
    pump();
}

#ifndef _WIN32
/* The buttons of an alert, from the right to the left, or from the top down when they are stacked */
static void collect_alert_buttons(GtkWidget *w, GtkWidget *dialog, NSMutableArray<NSArray<NSNumber *> *> *found) {
    if (g_object_get_data(G_OBJECT(w), "apekitten-response-id")) {
        double x = 0, y = 0;
#if CR_GTK == 4
        graphene_rect_t bounds;
        if (gtk_widget_compute_bounds(w, dialog, &bounds)) {
            x = bounds.origin.x;
            y = bounds.origin.y;
        }
#else
        int wx = 0, wy = 0;
        gtk_widget_translate_coordinates(w, dialog, 0, 0, &wx, &wy);
        x = wx;
        y = wy;
#endif
        NSInteger index = (NSInteger)(intptr_t)g_object_get_data(G_OBJECT(w), "apekitten-response-id") - NSAlertFirstButtonReturn;
        [found addObject:@[ @(y), @(-x), @(index) ]];
        return;
    }
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) collect_alert_buttons(c, dialog, found);
}

/* As measured on macOS: the button with Return is at the right (at the top when there are more than two) and is the
   highlighted one, the button with Escape is at the left (at the bottom), whatever the order they were added in. An alert
   whose first button has Escape highlights none, so that nobody takes "Cancel" for the answer which goes on. */
static void test_places_of_the_buttons_of_an_alert(void) {
    [NSApplication sharedApplication];
    NSString *enter = @"\r", *escape = @"\033", *none = @"";
    const struct { __unsafe_unretained NSArray<NSString *> *keys; const char *places; int highlighted; } cases[] = {
        { @[ enter ], "0", 0 },
        { @[ escape ], "0", -1 },
        { @[ enter, none ], "01", 0 },
        { @[ enter, escape ], "01", 0 },
        { @[ escape, none ], "10", -1 },
        { @[ escape, enter ], "10", 1 },
        { @[ none, none ], "01", -1 },
        { @[ none, enter ], "10", 1 },
        { @[ enter, none, none ], "012", 0 },
        { @[ enter, escape, none ], "021", 0 },
        { @[ escape, none, none ], "120", -1 },
        { @[ escape, enter, none ], "120", 1 },
        { @[ none, enter, none ], "102", 1 },
        { @[ enter, escape, none, none ], "0231", 0 },
    };
    NSWindow *parent = show_window(300, 220);
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        for (int sheet = 0; sheet < 2; sheet++) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = @"Places";
            for (NSString *key in cases[i].keys) [alert addButtonWithTitle:@"A button"].keyEquivalent = key;
            NSMutableString *places = [NSMutableString string];
            __block int highlighted = -1;
            BOOL stayed = NO;
            NSModalResponse code = answer_of_alert(alert, sheet ? parent : nil, YES, &stayed, ^{
                GtkWidget *dialog = open_alert();
                NSMutableArray<NSArray<NSNumber *> *> *found = [NSMutableArray array];
                collect_alert_buttons(dialog, dialog, found);
                [found sortUsingComparator:^NSComparisonResult(NSArray<NSNumber *> *a, NSArray<NSNumber *> *b) {
                    NSComparisonResult r = [a[0] compare:b[0]];
                    return r ? r : [a[1] compare:b[1]];
                }];
                for (NSArray<NSNumber *> *button in found) [places appendFormat:@"%@", button[2]];
                GtkWidget *defaultButton = gtk_window_get_default_widget(GTK_WINDOW(dialog));
                if (defaultButton && _cr_gtk_has_class(defaultButton, "suggested-action")) {
                    highlighted = (int)((intptr_t)g_object_get_data(G_OBJECT(defaultButton), "apekitten-response-id") -
                                        NSAlertFirstButtonReturn);
                }
                /* the button which has the focus takes Return and Space: the default one, or else the first */
                gtk_widget_activate(gtk_window_get_focus(GTK_WINDOW(dialog)));
            });
            ASSERT_STR_EQ(places.UTF8String, cases[i].places);
            ASSERT_EQ(highlighted, cases[i].highlighted);
            ASSERT_TRUE(!stayed);
            ASSERT_EQ(code, NSAlertFirstButtonReturn + MAX(cases[i].highlighted, 0));
        }
    }
    [parent close];
    pump();
}
#endif

/* --- The window list --- */

static BOOL listed(NSWindow *window) {
    for (NSWindow *w in NSApp.windows) {
        if (w == window) return YES;
    }
    return NO;
}

static void test_windows_are_listed_in_creation_order(void) {
    [NSApplication sharedApplication];
    NSUInteger before = NSApp.windows.count;
    NSWindow *first = new_window(100, 100), *second = new_window(100, 100);
    NSArray<NSWindow *> *windows = NSApp.windows;
    ASSERT_EQ(windows.count, before + 2);
    ASSERT_TRUE(windows[before] == first && windows[before + 1] == second);
    /* showing them in another order does not change it */
    [second makeKeyAndOrderFront:nil];
    [first makeKeyAndOrderFront:nil];
    pump();
    windows = NSApp.windows;
    ASSERT_TRUE(windows[before] == first && windows[before + 1] == second);
    [first close];
    [second close];
    pump();
}

static void test_windows_forget_released_windows(void) {
    NSUInteger before;
    __weak NSWindow *weak;
    @autoreleasepool {
        before = NSApp.windows.count;
        NSWindow *held = show_window(100, 100);
        [held close];
        pump();
        /* closed, but the program still has it */
        ASSERT_TRUE(listed(held));
        weak = held;
        held = nil;
        new_window(50, 50); /* never shown, released at once */
    }
    pump();
    ASSERT_TRUE(weak == nil);
    ASSERT_EQ(NSApp.windows.count, before);
}

/* As in AppKit, the application keeps a window while it is ordered in: a program may show one and let go of it. It
   goes when it is closed or ordered out and the program has no reference left. */
static void test_shown_window_is_kept_until_closed(void) {
    __weak NSWindow *weak;
    BOOL keptShown;
    @autoreleasepool {
        @autoreleasepool {
            weak = show_window(100, 100);
        }
        pump();
        keptShown = weak != nil && weak.isVisible && listed(weak);
        [weak close];
    }
    pump();
    ASSERT_TRUE(keptShown);
    ASSERT_TRUE(weak == nil);
    /* the same for a window which is ordered out */
    @autoreleasepool {
        @autoreleasepool {
            weak = show_window(100, 100);
        }
        pump();
        keptShown = weak != nil && weak.isVisible;
        [weak orderOut:nil];
    }
    pump();
    ASSERT_TRUE(keptShown);
    ASSERT_TRUE(weak == nil);
    /* a closed window which the program holds stays, and can be shown again */
    NSWindow *held = show_window(100, 100);
    [held close];
    pump();
    [held makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(held.isVisible);
    [held close];
    pump();
}

/* AppKit's defaults; the value changes nothing (see NSWindow.h) */
static void test_released_when_closed_defaults(void) {
    NSWindow *window = new_window(50, 50);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 50, 50)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    ASSERT_TRUE(window.releasedWhenClosed);
    ASSERT_TRUE(!panel.releasedWhenClosed);
}

/* (measured on macOS) */
static void test_hides_on_deactivate_defaults(void) {
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 50, 50)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    NSPanel *nonactivating = [[NSPanel alloc]
        initWithContentRect:NSMakeRect(0, 0, 50, 50)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskNonactivatingPanel
                    backing:NSBackingStoreBuffered
                      defer:NO];
    ASSERT_TRUE(!new_window(50, 50).hidesOnDeactivate);
    ASSERT_TRUE(panel.hidesOnDeactivate);
    ASSERT_TRUE(!nonactivating.hidesOnDeactivate);
    ASSERT_TRUE([NSColorPanel sharedColorPanel].hidesOnDeactivate);
    ASSERT_TRUE(![NSOpenPanel openPanel].hidesOnDeactivate && ![NSSavePanel savePanel].hidesOnDeactivate);
    panel.hidesOnDeactivate = NO;
    ASSERT_TRUE(!panel.hidesOnDeactivate);
}

/* --- Screen coordinates --- */

static BOOL screen_positions_known(void) {
#if !defined(_WIN32)
    /* a Wayland client is not told where its windows are */
    const char *display = G_OBJECT_TYPE_NAME(gdk_display_get_default());
    if (strcmp(display, "GdkWaylandDisplay") == 0) return NO;
#endif
    return YES;
}

/* Where the platform says the bottom left of the content is, Y up from the bottom of the primary monitor */
static NSPoint native_origin(NSWindow *window) {
    CGFloat primaryHeight = NSScreen.mainScreen.frame.size.height;
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(window);
    RECT client;
    GetClientRect(hwnd, &client);
    POINT p = { 0, client.bottom };
    ClientToScreen(hwnd, &p);
    double scale = window.backingScaleFactor;
    return NSMakePoint(p.x / scale, primaryHeight - p.y / scale);
#elif CR_GTK == 3
    GtkWidget *top = _cr_window_peer_widget([window _windowPeer]);
    int x = 0, y = 0;
    gdk_window_get_origin(gtk_widget_get_window(top), &x, &y);
    return NSMakePoint(x, primaryHeight - (y + gtk_widget_get_allocated_height(top)));
#else
    (void)primaryHeight;
    return [window convertPointToScreen:NSZeroPoint]; /* GTK 4 has no call to compare with */
#endif
}

static void test_screen_coordinates(void) {
    NSWindow *window = show_window(200, 100);
    [window center];
    pump();
    NSPoint origin = [window convertPointToScreen:NSZeroPoint];
    if (screen_positions_known()) {
        NSPoint native = native_origin(window);
        ASSERT_DOUBLE_EQ(origin.x, native.x, 1.0);
        ASSERT_DOUBLE_EQ(origin.y, native.y, 1.0);
        ASSERT_TRUE(origin.x > 0 && origin.y > 0);
    }
    NSPoint p = [window convertPointToScreen:NSMakePoint(10, 20)];
    ASSERT_DOUBLE_EQ(p.x, origin.x + 10, 0.01);
    ASSERT_DOUBLE_EQ(p.y, origin.y + 20, 0.01);
    NSPoint back = [window convertPointFromScreen:p];
    ASSERT_DOUBLE_EQ(back.x, 10, 0.01);
    ASSERT_DOUBLE_EQ(back.y, 20, 0.01);
    NSRect r = [window convertRectToScreen:NSMakeRect(5, 6, 7, 8)];
    ASSERT_DOUBLE_EQ(r.origin.x, origin.x + 5, 0.01);
    ASSERT_DOUBLE_EQ(r.origin.y, origin.y + 6, 0.01);
    ASSERT_DOUBLE_EQ(r.size.width, 7, 0.01);
    ASSERT_DOUBLE_EQ(r.size.height, 8, 0.01);
    r = [window convertRectFromScreen:r];
    ASSERT_DOUBLE_EQ(r.origin.x, 5, 0.01);
    ASSERT_DOUBLE_EQ(r.origin.y, 6, 0.01);
    [window close];
    pump();
}

/* --- The frame on the screen, NSScreen --- */

static void close_shown_windows(void);

/* The frame's origin is the bottom left of the window on the screen, the origin of window coordinates, as in AppKit */
static void test_frame_origin_is_on_the_screen(void) {
    NSWindow *window = new_window(200, 100);
    /* not shown yet: as large as asked for, no place yet */
    ASSERT_DOUBLE_EQ(window.frame.size.width, 200, 0.5);
    ASSERT_DOUBLE_EQ(window.frame.size.height, 100, 0.5);
    ASSERT_DOUBLE_EQ(window.frame.origin.x, 0, 0.01);
    ASSERT_DOUBLE_EQ(window.frame.origin.y, 0, 0.01);
    [window center];
    [window makeKeyAndOrderFront:nil];
    pump();
    if (screen_positions_known()) {
        NSPoint origin = [window convertPointToScreen:NSZeroPoint];
        NSPoint native = native_origin(window);
        ASSERT_TRUE(origin.x > 0 && origin.y > 0);
        ASSERT_DOUBLE_EQ(window.frame.origin.x, origin.x, 0.01);
        ASSERT_DOUBLE_EQ(window.frame.origin.y, origin.y, 0.01);
        ASSERT_DOUBLE_EQ(window.frame.origin.x, native.x, 1.0);
        ASSERT_DOUBLE_EQ(window.frame.origin.y, native.y, 1.0);
    }
    [window close];
    pump();
}

static void test_set_frame_origin_and_top_left_move_the_window(void) {
    if (!screen_positions_known()) return;
    NSWindow *window = show_window(200, 100);
    [window setFrameOrigin:NSMakePoint(150, 200)];
    pump();
    NSRect frame = window.frame;
    ASSERT_DOUBLE_EQ(frame.origin.x, 150, 1.0);
    ASSERT_DOUBLE_EQ(frame.origin.y, 200, 1.0);
    NSPoint native = native_origin(window);
    ASSERT_DOUBLE_EQ(native.x, 150, 1.0);
    ASSERT_DOUBLE_EQ(native.y, 200, 1.0);
    [window setFrameTopLeftPoint:NSMakePoint(90, 500)];
    pump();
    frame = window.frame;
    ASSERT_DOUBLE_EQ(NSMinX(frame), 90, 1.0);
    ASSERT_DOUBLE_EQ(NSMaxY(frame), 500, 1.0);
    [window close];
    pump();
}

static void test_set_frame_moves_and_sizes_a_placed_window(void) {
    /* sizes above 200 x 200: a GTK 3 window without a window manager is not made smaller than that here */
    NSWindow *window = show_window(220, 210);
    [window setFrame:NSMakeRect(120, 140, 300, 230) display:YES];
    pump();
    NSRect frame = window.frame;
    ASSERT_DOUBLE_EQ(frame.size.width, 300, 1.0);
    ASSERT_DOUBLE_EQ(frame.size.height, 230, 1.0);
    if (screen_positions_known()) {
        ASSERT_DOUBLE_EQ(frame.origin.x, 120, 1.0);
        ASSERT_DOUBLE_EQ(frame.origin.y, 140, 1.0);
        /* a new height with the top kept where it is, as a window which switches its pane asks for */
        NSRect taller = NSMakeRect(frame.origin.x, NSMaxY(frame) - 240, 300, 240);
        [window setFrame:taller display:YES];
        pump();
        ASSERT_DOUBLE_EQ(NSMaxY(window.frame), NSMaxY(frame), 1.0);
        ASSERT_DOUBLE_EQ(window.frame.size.height, 240, 1.0);
    }
    [window close];
    pump();
}

static NSWindow *window_at(CGFloat x, CGFloat y, CGFloat width, CGFloat height) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(x, y, width, height)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

/* The origin given to a new window is where it opens (all measured on macOS: also next to a main window, after
   -setFrame:display:, and with the top kept by -setContentSize:). A title bar which the window manager adds may move
   the content down by its height. */
static void test_window_opens_at_its_origin(void) {
    close_shown_windows();
    NSWindow *main = show_window(600, 400);
    NSWindow *window = window_at(130, 160, 300, 220);
    ASSERT_DOUBLE_EQ(window.frame.origin.x, 130, 0.01);
    ASSERT_DOUBLE_EQ(window.frame.origin.y, 160, 0.01);
    [window makeKeyAndOrderFront:nil];
    pump();
    if (screen_positions_known()) {
        ASSERT_DOUBLE_EQ(native_origin(window).x, 130, 12.0);
        ASSERT_DOUBLE_EQ(native_origin(window).y, 160, 40.0);
        /* shown again it is where it was */
        NSPoint before = native_origin(window);
        [window orderOut:nil];
        pump();
        [window makeKeyAndOrderFront:nil];
        pump();
        ASSERT_DOUBLE_EQ(native_origin(window).x, before.x, 1.0);
        ASSERT_DOUBLE_EQ(native_origin(window).y, before.y, 40.0);
    }
    [window close];

    window = window_at(10, 20, 300, 220);
    [window setFrame:NSMakeRect(210, 120, 320, 240) display:NO];
    ASSERT_TRUE(NSEqualRects(window.frame, NSMakeRect(210, 120, 320, 240)));
    [window setContentSize:NSMakeSize(320, 230)];
    ASSERT_DOUBLE_EQ(window.frame.origin.y, 130, 0.01);
    [window makeKeyAndOrderFront:nil];
    pump();
    if (screen_positions_known()) {
        ASSERT_DOUBLE_EQ(native_origin(window).x, 210, 12.0);
        ASSERT_DOUBLE_EQ(native_origin(window).y, 130, 40.0);
    }
    [window close];
    [main close];
    pump();
}

/* As on macOS, a window with a title bar never opens where it cannot be reached */
static void test_window_opens_inside_the_screen(void) {
    if (!screen_positions_known()) return;
    close_shown_windows();
    NSRect area = NSScreen.screens[0].visibleFrame;
    const NSPoint asked[] = { { 100, -150 }, { 100, NSMaxY(area) - 40 }, { -200, 200 }, { NSMaxX(area) - 40, 200 },
                              { 9000, 9000 }, { -9000, -9000 } };
    for (size_t i = 0; i < sizeof(asked) / sizeof(asked[0]); i++) {
        NSWindow *window = window_at(asked[i].x, asked[i].y, 300, 220);
        [window makeKeyAndOrderFront:nil];
        pump();
        NSRect r = { native_origin(window), window.frame.size };
        ASSERT_TRUE(NSMinX(r) >= NSMinX(area) - 1.0 && NSMaxX(r) <= NSMaxX(area) + 12.0);
        ASSERT_TRUE(NSMaxY(r) <= NSMaxY(area) + 1.0 && NSMinY(r) >= NSMinY(area) - 40.0);
        [window close];
    }
    /* one which is too high has its top on the screen */
    NSWindow *window = window_at(100, 100, 300, area.size.height + 200);
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(native_origin(window).y + window.frame.size.height <= NSMaxY(area) + 1.0);
    [window close];
    pump();
}

/* As measured on macOS: a resizable window with a title bar which is larger than the screen is made as small as the part
   of it which windows may use, when it is shown and when it is given a size later; one which is not resizable keeps its
   size. Without a screen position (Wayland) the sizes are the same. */
static void test_window_larger_than_the_screen_is_made_smaller(void) {
    close_shown_windows();
    NSRect area = NSScreen.screens[0].visibleFrame;
    const NSSize large = NSMakeSize(300, area.size.height + 200);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, large.width, large.height)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
#ifndef _WIN32 /* (Windows makes no window much larger than the screen, shown or not) */
    ASSERT_DOUBLE_EQ(window.frame.size.height, large.height, 0.5); /* not before it is shown */
#endif
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(window.frame.size.height <= area.size.height + 0.5);
    ASSERT_TRUE(window.frame.size.height >= area.size.height - 60.0);
    ASSERT_DOUBLE_EQ(window.frame.size.width, 300, 0.5);

    [window setContentSize:NSMakeSize(280, 200)];
    pump();
    ASSERT_DOUBLE_EQ(window.frame.size.height, 200, 0.5);
    [window setContentSize:NSMakeSize(280, large.height)];
    pump();
    ASSERT_TRUE(window.frame.size.height <= area.size.height + 0.5);
    ASSERT_TRUE(window.frame.size.height >= area.size.height - 60.0);
    [window setFrame:NSMakeRect(50, 50, 300, 200) display:YES];
    [window setFrame:NSMakeRect(50, 50, area.size.width + 200, 200) display:YES];
    pump();
    ASSERT_TRUE(window.frame.size.width <= area.size.width + 0.5);
    ASSERT_DOUBLE_EQ(window.frame.size.height, 200, 0.5);
    [window close];
    pump();

#if !defined(_WIN32) && CR_GTK == 3 /* (GTK4 and Windows limit every window themselves) */
    window = window_at(100, 100, large.width, large.height); /* not resizable */
    [window makeKeyAndOrderFront:nil];
    pump();
    CGFloat height = window.frame.size.height;
    [window close];
    pump();
    ASSERT_DOUBLE_EQ(height, large.height, 0.5);
#endif
}

@interface CRCascadeController : NSWindowController
@property (nonatomic, assign) NSPoint origin;
@property (nonatomic, assign) BOOL centred;
@property (nonatomic, copy) NSString *name;
@end
@implementation CRCascadeController
- (void)loadWindow {
    NSWindow *window = window_at(self.origin.x, self.origin.y, 300, 200);
    window.releasedWhenClosed = NO;
    window.crCentersWhenFirstShown = self.centred;
    if (self.name) window.frameAutosaveName = self.name;
    self.window = window;
}
@end

static CRCascadeController *cascade_controller(CGFloat x, CGFloat y) {
    CRCascadeController *controller = [[CRCascadeController alloc] init];
    controller.origin = NSMakePoint(x, y);
    return controller;
}

/* The top left of the window of the controller, first shown now */
static NSPoint shown_top_left(CRCascadeController *controller) {
    [controller showWindow:nil];
    pump();
    NSRect frame = controller.window.frame;
    return NSMakePoint(NSMinX(frame), NSMaxY(frame));
}

/* As measured on macOS: the windows which the controllers load are shown a step of 29 points down and to the right of
   each other, wherever they were made; not when the controller says NO. Shown again a window stays. A window with a saved
   frame and one which asks to be centred are left alone (this is not AppKit's). */
static void test_window_controllers_cascade_their_windows(void) {
    ASSERT_TRUE([[NSWindowController alloc] initWithWindow:nil].shouldCascadeWindows);
    ASSERT_TRUE([[NSWindowController alloc] init].shouldCascadeWindows);
    if (!screen_positions_known()) return;
    close_shown_windows();
    CRCascadeController *first = cascade_controller(100, 300), *second = cascade_controller(260, 340);
    CRCascadeController *third = cascade_controller(100, 300), *own = cascade_controller(150, 310);
    NSPoint a = shown_top_left(first), b = shown_top_left(second);
    own.shouldCascadeWindows = NO;
    NSPoint o = shown_top_left(own);
    CRCascadeController *centred = cascade_controller(100, 300);
    centred.centred = YES;
    NSPoint c = shown_top_left(centred);
    CRCascadeController *saved = cascade_controller(100, 300);
    saved.name = @"CRCascadeTest";
    NSString *key = @"NSWindow Frame CRCascadeTest";
    [NSUserDefaults.standardUserDefaults setObject:@[ @222, @444, @300, @200 ] forKey:key];
    NSPoint s = shown_top_left(saved);
    NSPoint d = shown_top_left(third);
    [second close];
    NSPoint again = shown_top_left(second);
    for (CRCascadeController *controller in @[ first, second, third, own, centred, saved ]) [controller close];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
    pump();
    ASSERT_DOUBLE_EQ(b.x - a.x, 29, 1.0);
    ASSERT_DOUBLE_EQ(a.y - b.y, 29, 1.0);
    ASSERT_DOUBLE_EQ(o.x, 150, 12.0);
    ASSERT_DOUBLE_EQ(o.y, 510, 40.0);
    ASSERT_TRUE(fabs(c.x - b.x - 29) > 2.0 || fabs(b.y - c.y - 29) > 2.0);
    ASSERT_DOUBLE_EQ(s.x, 222, 12.0);
    ASSERT_DOUBLE_EQ(s.y, 444, 40.0);
    ASSERT_DOUBLE_EQ(d.x - b.x, 29, 1.0);
    ASSERT_DOUBLE_EQ(b.y - d.y, 29, 1.0);
    ASSERT_DOUBLE_EQ(again.x, b.x, 1.0);
    ASSERT_DOUBLE_EQ(again.y, b.y, 40.0);
}

/* As measured on macOS: the zero point does not move the window; the other edge follows when there is no more room */
static void test_cascade_top_left_from_point(void) {
    if (!screen_positions_known()) return;
    NSRect area = NSScreen.screens[0].visibleFrame;
    NSWindow *window = window_at(100, 300, 300, 200);
    NSPoint next = [window cascadeTopLeftFromPoint:NSZeroPoint];
    ASSERT_TRUE(NSEqualPoints(window.frame.origin, NSMakePoint(100, 300)));
    ASSERT_TRUE(NSEqualPoints(next, NSMakePoint(129, 471)));
    next = [window cascadeTopLeftFromPoint:next];
    ASSERT_DOUBLE_EQ(window.frame.origin.x, 129, 1.0);
    ASSERT_DOUBLE_EQ(NSMaxY(window.frame), 471, 1.0);
    ASSERT_TRUE(NSEqualPoints(next, NSMakePoint(158, 442)));
    next = [window cascadeTopLeftFromPoint:NSMakePoint(NSMaxX(area) - 100, 471)];
    ASSERT_DOUBLE_EQ(window.frame.origin.x, NSMinX(area) + 14, 1.0);
    next = [window cascadeTopLeftFromPoint:NSMakePoint(158, NSMinY(area) + 100)];
    ASSERT_TRUE(NSMaxY(window.frame) > NSMaxY(area) - 80 && NSMaxY(window.frame) <= NSMaxY(area));
    ASSERT_DOUBLE_EQ(next.x, 187, 1.0);
}

/* A window which asks to be centred is, with the size it has by then: -setFrame: does not place it */
static void test_set_frame_before_the_first_show_of_a_centred_window(void) {
    close_shown_windows();
    NSWindow *window = new_window(200, 100);
    window.crCentersWhenFirstShown = YES;
    [window setFrame:NSMakeRect(0, 0, 300, 150) display:NO];
    ASSERT_DOUBLE_EQ(window.frame.size.width, 300, 0.5);
    ASSERT_DOUBLE_EQ(window.frame.size.height, 150, 0.5);
    [window makeKeyAndOrderFront:nil];
    pump();
    if (screen_positions_known()) {
        NSRect screen = NSScreen.mainScreen.frame;
        NSRect r = window.frame;
        ASSERT_DOUBLE_EQ(NSMidX(r), NSMidX(screen), 10.0);
        ASSERT_TRUE(NSMidY(r) > NSMidY(screen) - 1.0);
    }
    [window close];
    pump();
}

/* The part of the primary monitor which windows may use, as the system says */
static BOOL native_primary_work_area(NSRect *out) {
#ifdef _WIN32
    POINT origin = { 0, 0 };
    MONITORINFO info = { .cbSize = sizeof(info) };
    if (!GetMonitorInfoW(MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY), &info)) return NO;
    double height = GetSystemMetrics(SM_CYSCREEN);
    double scale = NSScreen.screens[0].backingScaleFactor;
    *out = NSMakeRect(info.rcWork.left / scale, (height - info.rcWork.bottom) / scale,
                      (info.rcWork.right - info.rcWork.left) / scale, (info.rcWork.bottom - info.rcWork.top) / scale);
    return YES;
#elif CR_GTK == 3
    GdkMonitor *monitor = gdk_display_get_monitor(gdk_display_get_default(), 0);
    if (!monitor) return NO;
    GdkRectangle geo, work;
    gdk_monitor_get_geometry(monitor, &geo);
    gdk_monitor_get_workarea(monitor, &work);
    *out = NSMakeRect(work.x, geo.y + geo.height - (work.y + work.height), work.width, work.height);
    return YES;
#else
    (void)out;
    return NO; /* GTK 4 has no portable call to compare with */
#endif
}

static void test_screens_list_the_monitors_with_their_work_areas(void) {
    NSArray<NSScreen *> *screens = NSScreen.screens;
    ASSERT_TRUE(screens.count >= 1);
    NSRect primary = screens[0].frame;
    /* screen coordinates start at the bottom left of the primary monitor */
    ASSERT_DOUBLE_EQ(primary.origin.x, 0, 0.01);
    ASSERT_DOUBLE_EQ(primary.origin.y, 0, 0.01);
    ASSERT_TRUE(primary.size.width > 0 && primary.size.height > 0);
    for (NSScreen *screen in screens) {
        NSRect frame = screen.frame, visible = screen.visibleFrame;
        ASSERT_TRUE(visible.size.width > 0 && visible.size.height > 0);
        ASSERT_TRUE(NSMinX(visible) >= NSMinX(frame) && NSMinY(visible) >= NSMinY(frame) &&
                    NSMaxX(visible) <= NSMaxX(frame) && NSMaxY(visible) <= NSMaxY(frame));
        ASSERT_TRUE(screen.backingScaleFactor >= 1.0);
    }
    NSRect native;
    if (native_primary_work_area(&native)) {
        NSRect visible = screens[0].visibleFrame;
        ASSERT_DOUBLE_EQ(visible.origin.x, native.origin.x, 0.5);
        ASSERT_DOUBLE_EQ(visible.origin.y, native.origin.y, 0.5);
        ASSERT_DOUBLE_EQ(visible.size.width, native.size.width, 0.5);
        ASSERT_DOUBLE_EQ(visible.size.height, native.size.height, 0.5);
    }
    /* the screen of a window on the primary monitor is that monitor, with its work area */
    NSWindow *window = show_window(200, 100);
    NSScreen *own = window.screen;
    ASSERT_TRUE(NSEqualRects(own.frame, primary));
    ASSERT_TRUE(NSEqualRects(own.visibleFrame, screens[0].visibleFrame));
    [window close];
    pump();
}

/* Horizontally in the middle, vertically above it */
static BOOL is_centred(NSWindow *window) {
    NSRect screen = NSScreen.mainScreen.frame;
    NSRect r = [window convertRectToScreen:NSMakeRect(0, 0, 200, 100)];
    BOOL ok = fabs(NSMidX(r) - NSMidX(screen)) <= 10.0 && NSMidY(r) > NSMidY(screen) && NSMaxY(r) < NSMaxY(screen);
    if (!ok) {
        fprintf(stderr, "  window %.0f,%.0f in screen %.0fx%.0f\n", r.origin.x, r.origin.y, screen.size.width,
                screen.size.height);
    }
    return ok;
}

static void test_center_before_showing(void) {
    NSWindow *window = new_window(200, 100);
    [window center];
    if (screen_positions_known()) ASSERT_TRUE(is_centred(window));
    [window makeKeyAndOrderFront:nil];
    pump();
    if (screen_positions_known()) ASSERT_TRUE(is_centred(window));
    [window close];
    pump();
}

/* --- Where a new window first appears --- */

/* The middle of the content of a window on the screen, Y up */
static NSPoint content_middle(NSWindow *window, CGFloat width, CGFloat height) {
    NSRect r = [window convertRectToScreen:NSMakeRect(0, 0, width, height)];
    return NSMakePoint(NSMidX(r), NSMidY(r));
}

/* Windows which earlier tests left shown would be the one the new window is centred over */
static void close_shown_windows(void) {
    for (NSWindow *w in [NSApp.windows copy]) {
        if (w.isVisible) [w close];
    }
    pump();
}

static void test_window_first_shown_over_the_main_window(void) {
    if (!screen_positions_known()) return;
    close_shown_windows();
    NSWindow *main = new_window(600, 400);
    [main center];
    [main makeKeyAndOrderFront:nil];
    pump();
    NSWindow *other = new_window(200, 100);
    other.crCentersWhenFirstShown = YES;
    [other makeKeyAndOrderFront:nil];
    pump();
    /* (the toolkit may make a window larger than asked for: its real size is the one which is centred) */
    NSPoint m = content_middle(main, main.frame.size.width, main.frame.size.height);
    NSPoint o = content_middle(other, other.frame.size.width, other.frame.size.height);
    ASSERT_DOUBLE_EQ(o.x, m.x, 12.0);
    ASSERT_DOUBLE_EQ(o.y, m.y, 40.0);
    /* never moved afterwards: not by hiding and showing it, not by another window */
    NSPoint before = [other convertPointToScreen:NSZeroPoint];
    [other orderOut:nil];
    pump();
    NSWindow *third = show_window(100, 100);
    [other makeKeyAndOrderFront:nil];
    pump();
    NSPoint after = [other convertPointToScreen:NSZeroPoint];
    ASSERT_DOUBLE_EQ(after.x, before.x, 1.0);
    ASSERT_DOUBLE_EQ(after.y, before.y, 1.0);
    [third close];
    [other close];
    [main close];
    pump();
}

static void test_window_with_a_chosen_place_is_not_moved(void) {
    if (!screen_positions_known()) return;
    close_shown_windows();
    NSWindow *main = new_window(600, 400);
    [main center];
    [main makeKeyAndOrderFront:nil];
    pump();
    NSWindow *other = new_window(200, 100);
    [other center];
    [other makeKeyAndOrderFront:nil];
    pump();
    /* -center puts it above the middle of the screen (a third of the free room above it); over the main window it
       would have the same middle as that (which is -center'ed too, but is higher) */
    NSPoint m = content_middle(main, main.frame.size.width, main.frame.size.height);
    NSPoint o = content_middle(other, other.frame.size.width, other.frame.size.height);
    ASSERT_DOUBLE_EQ(o.x, m.x, 12.0);
    ASSERT_TRUE(fabs(o.y - m.y) > 10.0);
    NSRect screen = NSScreen.mainScreen.frame;
    CGFloat room = screen.size.height - other.frame.size.height;
    NSRect r = [other convertRectToScreen:NSMakeRect(0, 0, other.frame.size.width, other.frame.size.height)];
    ASSERT_DOUBLE_EQ(NSMaxY(screen) - NSMaxY(r), room / 3.0, 45.0); /* (a title bar may be above the content) */
    [other close];
    [main close];
    pump();
}

static BOOL is_over(NSWindow *sheet, NSWindow *parent) {
    NSPoint p = content_middle(parent, parent.frame.size.width, parent.frame.size.height);
    NSPoint s = content_middle(sheet, sheet.frame.size.width, sheet.frame.size.height);
    BOOL ok = fabs(p.x - s.x) <= 12.0 && fabs(p.y - s.y) <= 40.0;
    if (!ok) fprintf(stderr, "  sheet at %.0f,%.0f, parent at %.0f,%.0f\n", s.x, s.y, p.x, p.y);
    return ok;
}

static void test_sheet_is_a_dialog_over_its_parent(void) {
    if (!screen_positions_known()) return;
    close_shown_windows();
    NSWindow *parent = new_window(400, 300);
    [parent setFrameOrigin:NSMakePoint(60, 80)]; /* not in the middle of the screen */
    [parent makeKeyAndOrderFront:nil];
    pump();
    NSWindow *sheet = new_window(200, 100);
    [parent beginSheet:sheet completionHandler:nil];
    pump();
#if defined(_WIN32) || CR_GTK == 3
    ASSERT_TRUE(is_over(sheet, parent)); /* (with GTK 4 only a window manager places it) */
#endif
#if !defined(_WIN32) && CR_GTK == 3
    GdkWindow *native = gtk_widget_get_window([sheet _gtkWindowWidget]);
    ASSERT_EQ(gdk_window_get_type_hint(native), GDK_WINDOW_TYPE_HINT_DIALOG);
    GdkWMDecoration decorations = GDK_DECOR_ALL;
    ASSERT_TRUE(gdk_window_get_decorations(native, &decorations));
    ASSERT_EQ(decorations & (GDK_DECOR_ALL | GDK_DECOR_MINIMIZE | GDK_DECOR_MAXIMIZE), 0);
#endif
    [parent endSheet:sheet];
    pump();
#if !defined(_WIN32) && CR_GTK == 3
    ASSERT_EQ(gdk_window_get_type_hint(native), GDK_WINDOW_TYPE_HINT_NORMAL);
#endif

    /* the same sheet again after its parent has moved */
    [parent setFrameOrigin:NSMakePoint(260, 180)];
    pump();
    [parent beginSheet:sheet completionHandler:nil];
    pump();
#if defined(_WIN32) || CR_GTK == 3
    ASSERT_TRUE(is_over(sheet, parent));
#endif
    [parent endSheet:sheet];

    /* a window which the program centred on the screen before it became a sheet */
    NSWindow *centred = new_window(200, 100);
    [centred center];
    [parent beginSheet:centred completionHandler:nil];
    pump();
    ASSERT_TRUE(is_over(centred, parent));
    [parent endSheet:centred];
    [parent close];
    pump();
}

static void test_window_frame_autosave(void) {
    if (!screen_positions_known()) return;
    NSString *name = @"ApeKittenTestFrame";
    NSString *key = @"NSWindow Frame ApeKittenTestFrame";
    close_shown_windows();
    CGFloat screenHeight = NSScreen.mainScreen.frame.size.height;
    [[NSUserDefaults standardUserDefaults] setObject:@[ @120, @(screenHeight - 160.0), @200, @100 ] forKey:key];
    NSWindow *main = show_window(600, 400);
    NSWindow *window = new_window(200, 100);
    window.frameAutosaveName = name;
    [window makeKeyAndOrderFront:nil];
    pump();
    NSPoint origin = [window convertPointToScreen:NSZeroPoint];
    ASSERT_DOUBLE_EQ(origin.x, 120.0, 12.0);
    ASSERT_DOUBLE_EQ(origin.y + window.frame.size.height, screenHeight - 160.0, 45.0); /* (no title bar in the content) */
    /* hiding saves where it is now */
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
    [window orderOut:nil];
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
    ASSERT_EQ(saved.count, 4);
    ASSERT_DOUBLE_EQ([saved[0] doubleValue], 120.0, 12.0);
    ASSERT_DOUBLE_EQ([saved[2] doubleValue], 200.0, 1.0);
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
    [window close];
    [main close];
    pump();
}

/* A saved size which is less than the content needs now: the window opens as large as the content needs, at its place */
static void test_saved_frame_smaller_than_the_content(void) {
    if (!screen_positions_known()) return;
    NSString *name = @"ApeKittenTestSmallFrame";
    NSString *key = @"NSWindow Frame ApeKittenTestSmallFrame";
    CGFloat screenHeight = NSScreen.mainScreen.frame.size.height;
    [[NSUserDefaults standardUserDefaults] setObject:@[ @120, @(screenHeight - 160.0), @90, @30 ] forKey:key];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 300)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSView *content = window.contentView, *view = [[NSView alloc] initWithFrame:NSZeroRect];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:content.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [view.widthAnchor constraintGreaterThanOrEqualToConstant:320],
        [view.heightAnchor constraintGreaterThanOrEqualToConstant:150],
    ]];
    window.frameAutosaveName = name;
    [window makeKeyAndOrderFront:nil];
    pump();
    NSSize size = window.contentView.frame.size, inner = view.frame.size;
    CGFloat x = [window convertPointToScreen:NSZeroPoint].x;
    [window close];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
    pump();
    ASSERT_DOUBLE_EQ(size.width, 320.0, 1.0);
    ASSERT_DOUBLE_EQ(size.height, 150.0, 1.0);
    ASSERT_DOUBLE_EQ(inner.width, 320.0, 1.0);
    ASSERT_DOUBLE_EQ(inner.height, 150.0, 1.0);
    ASSERT_DOUBLE_EQ(x, 120.0, 12.0);
}

/* The window with its title bar and its menu bar on the screen as the platform tells (Y up), without the borders beside
   and below the content */
static NSRect native_whole(NSWindow *window) {
    NSPoint origin = native_origin(window);
    NSSize size = window.frame.size;
    CGFloat top = origin.y + size.height;
#ifdef _WIN32
    RECT outer;
    GetWindowRect(_cr_win32_window_hwnd(window), &outer);
    top = NSScreen.mainScreen.frame.size.height - outer.top / window.backingScaleFactor;
#elif CR_GTK == 3
    GdkRectangle outer;
    gdk_window_get_frame_extents(gtk_widget_get_window(_cr_window_peer_widget([window _windowPeer])), &outer);
    top = NSScreen.mainScreen.frame.size.height - outer.y;
#endif
    return NSMakeRect(origin.x, origin.y, size.width, top - origin.y);
}

/* Where a new resizable window opens with this saved frame (x and the top of the window with its borders, the size of
   the frame); with shownFirst it gets the frame while it is shown */
static NSRect restored_whole(CGFloat x, CGFloat top, CGFloat width, CGFloat height, BOOL shownFirst) {
    NSString *name = @"ApeKittenTestRestored", *key = @"NSWindow Frame ApeKittenTestRestored";
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 300, 220)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    if (shownFirst) {
        [window makeKeyAndOrderFront:nil];
        pump();
    }
    [[NSUserDefaults standardUserDefaults] setObject:@[ @(x), @(top), @(width), @(height) ] forKey:key];
    if (shownFirst) {
        [window setFrameUsingName:name];
    } else {
        window.frameAutosaveName = name;
        [window makeKeyAndOrderFront:nil];
    }
    pump();
    NSRect whole = native_whole(window);
    window.frameAutosaveName = @"";
    [window close];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
    pump();
    return whole;
}

/* How far below the upper edge of the screen the top of a window may be which was put there: Wine on a Mac moves a shown
   one down by 2 pixels */
#ifdef _WIN32
#define CR_TOP_GAP 3.0
#else
#define CR_TOP_GAP 1.0
#endif

/* As measured on macOS: a window whose saved frame is not all on the screen (it was saved on a larger one, for example)
   opens inside of it, moved as little as needed; the title bar and the menu bar count */
static void test_saved_frame_beyond_the_screen_opens_inside(void) {
    if (!screen_positions_known()) return;
    close_shown_windows();
    NSMenu *before = NSApp.mainMenu;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Main"];
    [menu addItemWithTitle:@"File" action:nil keyEquivalent:@""].submenu = [[NSMenu alloc] initWithTitle:@"File"];
    NSRect area = NSScreen.screens[0].visibleFrame;
    const CGFloat left = NSMinX(area), right = NSMaxX(area), top = NSMaxY(area), bottom = NSMinY(area);
    const CGFloat w = 300, h = 220;
    NSRect r[2][9];
    for (int withMenu = 0; withMenu < 2; withMenu++) {
        NSRect *at = r[withMenu];
        NSApp.mainMenu = withMenu ? menu : nil;
        at[0] = restored_whole(150, top + 100, w, h, NO);     /* the title bar above, the rest on the screen */
        at[1] = restored_whole(150, top * 1.5, w, h, NO);     /* the top of a screen with more points */
        at[2] = restored_whole(150, bottom + 100, w, h, NO);  /* the lower part below the screen */
        at[3] = restored_whole(150, bottom - 500, w, h, NO);  /* all of it */
        at[4] = restored_whole(left - 100, top - 60, w, h, NO);
        at[5] = restored_whole(left - 2000, top - 60, w, h, NO);
        at[6] = restored_whole(right - 100, top - 60, w, h, NO);
        at[7] = restored_whole(right + 2000, top - 60, w, h, NO);
        at[8] = restored_whole(left - 50, top + 100, NSWidth(area) + 200, NSHeight(area) + 200, NO); /* larger */
    }
    NSApp.mainMenu = before;
    for (int withMenu = 0; withMenu < 2; withMenu++) {
        const NSRect *at = r[withMenu];
        for (int i = 0; i < 9; i++) {
            ASSERT_TRUE(NSMaxY(at[i]) <= top + 1.0); /* the title bar can be reached */
            ASSERT_TRUE(NSMinX(at[i]) >= left - 1.0 && NSMinX(at[i]) < right - 100.0);
        }
        ASSERT_DOUBLE_EQ(NSMaxY(at[0]), top, CR_TOP_GAP);
        ASSERT_DOUBLE_EQ(NSMinX(at[0]), 150, 12.0);
        ASSERT_DOUBLE_EQ(NSMaxY(at[1]), top, CR_TOP_GAP);
        ASSERT_DOUBLE_EQ(NSMinY(at[2]), bottom, 40.0); /* (X11: the title bar is not known before) */
        ASSERT_DOUBLE_EQ(NSMinY(at[3]), bottom, 40.0);
        ASSERT_DOUBLE_EQ(NSMinX(at[4]), left, 1.0);
        ASSERT_DOUBLE_EQ(NSMaxY(at[4]), top - 60, 1.0);
        ASSERT_DOUBLE_EQ(NSMinX(at[5]), left, 1.0);
        ASSERT_DOUBLE_EQ(NSMaxX(at[6]), right, 1.0);
        ASSERT_DOUBLE_EQ(NSMaxX(at[7]), right, 1.0);
        ASSERT_DOUBLE_EQ(NSMaxY(at[8]), top, CR_TOP_GAP);
        ASSERT_DOUBLE_EQ(NSWidth(at[8]), NSWidth(area), 1.0);
    }
}

/* One which fits opens exactly where it was; so does one which touches the edges with its borders outside */
static void test_saved_frame_which_fits_is_not_moved(void) {
    if (!screen_positions_known()) return;
    close_shown_windows();
    NSRect area = NSScreen.screens[0].visibleFrame;
    CGFloat border = 0.0;
#ifdef _WIN32
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 300, 220)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window makeKeyAndOrderFront:nil];
    pump();
    RECT outer;
    GetWindowRect(_cr_win32_window_hwnd(window), &outer);
    border = native_origin(window).x - outer.left / window.backingScaleFactor;
    [window close];
    pump();
#endif
    const NSPoint corners[] = { { 150, NSMaxY(area) - 70 },
                                { NSMinX(area) - border, NSMaxY(area) - (CR_TOP_GAP - 1.0) },
                                { NSMaxX(area) - 300 - border, NSMaxY(area) - 33 } };
    for (size_t i = 0; i < sizeof(corners) / sizeof(corners[0]); i++) {
        NSRect r = restored_whole(corners[i].x, corners[i].y, 300, 220, NO);
        ASSERT_DOUBLE_EQ(NSMinX(r), corners[i].x + border, 0.5);
        ASSERT_DOUBLE_EQ(NSMaxY(r), corners[i].y, 0.5);
        ASSERT_DOUBLE_EQ(NSWidth(r), 300, 0.5);
    }
}

/* As measured on macOS: a window which is shown keeps a saved place partly beside or below the screen, but comes down
   when the title bar would be above it, and onto the screen when nothing of it would be there */
static void test_saved_frame_taken_while_shown(void) {
    if (!screen_positions_known()) return;
    close_shown_windows();
    NSRect area = NSScreen.screens[0].visibleFrame;
    const CGFloat top = NSMaxY(area), bottom = NSMinY(area);
    NSRect above = restored_whole(150, top + 100, 300, 220, YES);
    NSRect below = restored_whole(150, bottom + 100, 300, 220, YES);
    NSRect left = restored_whole(NSMinX(area) - 100, top - 60, 300, 220, YES);
    NSRect gone = restored_whole(NSMinX(area) - 2000, top - 60, 300, 220, YES);
    ASSERT_DOUBLE_EQ(NSMaxY(above), top, CR_TOP_GAP);
    ASSERT_DOUBLE_EQ(NSMaxY(below), bottom + 100, 1.0);
    ASSERT_DOUBLE_EQ(NSMinX(left), NSMinX(area) - 100, 12.0);
    ASSERT_DOUBLE_EQ(NSMinX(gone), NSMinX(area), 1.0);
}

/* --- The size the user gives a window --- */

/* As if the user dragged the edge of the window (the size is the client area's) */
static void user_resizes(NSWindow *window, int width, int height) {
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(window);
    RECT outer, client;
    GetWindowRect(hwnd, &outer);
    GetClientRect(hwnd, &client);
    int w = (int)(width * window.backingScaleFactor + 0.5) + (outer.right - outer.left) - client.right;
    int h = (int)(height * window.backingScaleFactor + 0.5) + (outer.bottom - outer.top) - client.bottom;
    SetWindowPos(hwnd, NULL, 0, 0, w, h, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
#else
    _cr_gtk_window_set_size([window _gtkWindowWidget], width, height);
#endif
    pump();
}

static NSWindow *show_resizable_window(int width, int height) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    window.minSize = NSMakeSize(200, 100);
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

#define ASSERT_WINDOW_SIZE(window, w, h)                          \
    do {                                                          \
        ASSERT_DOUBLE_EQ((window).frame.size.width, (w), 1.0);    \
        ASSERT_DOUBLE_EQ((window).frame.size.height, (h), 1.0);   \
    } while (0)

static void test_window_keeps_the_users_size(void) {
    close_shown_windows();
    NSWindow *window = show_resizable_window(480, 270);
    CGFloat chrome = window.frame.size.height - 270.0; /* a menu bar inside the window */
    user_resizes(window, 640, 400);
    ASSERT_WINDOW_SIZE(window, 640.0, 400.0);

    /* brought to the front while it is shown */
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_WINDOW_SIZE(window, 640.0, 400.0);

    /* closed, or ordered out, and shown again */
    [window close];
    pump();
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_WINDOW_SIZE(window, 640.0, 400.0);
    [window orderOut:nil];
    pump();
    [window orderFront:nil];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_WINDOW_SIZE(window, 640.0, 400.0);

    /* another content view */
    window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    pump();
    ASSERT_WINDOW_SIZE(window, 640.0, 400.0);

    /* a size which the program chooses still counts, shown or not */
    [window setContentSize:NSMakeSize(500, 300)];
    pump();
    ASSERT_WINDOW_SIZE(window, 500.0, 300.0 + chrome);
    user_resizes(window, 640, 400);
    [window close];
    pump();
    [window setContentSize:NSMakeSize(500, 300)];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_WINDOW_SIZE(window, 500.0, 300.0 + chrome);
    [window setContentSize:NSMakeSize(520, 320)];
    [window makeKeyAndOrderFront:nil]; /* before the toolkit has done it */
    pump();
    ASSERT_WINDOW_SIZE(window, 520.0, 320.0 + chrome);
    [window close];
    pump();
}

#ifndef _WIN32
#define ASSERT_CONTENT_SIZE(window, w, h)                                    \
    do {                                                                     \
        ASSERT_DOUBLE_EQ((window).contentView.frame.size.width, (w), 0.5);   \
        ASSERT_DOUBLE_EQ((window).contentView.frame.size.height, (h), 0.5);  \
    } while (0)

/* A title bar which GTK draws inside its window (as on most Wayland compositors) takes nothing from the content, and
   the frame does not count it: a frame which is saved and set again would make the window grow */
static void test_title_bar_of_the_toolkit_is_not_part_of_the_size(void) {
    close_shown_windows();
    for (int resizable = 0; resizable < 2; resizable++) {
        NSWindowStyleMask mask = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable;
        if (resizable) mask |= NSWindowStyleMaskResizable;
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 200)
                                                       styleMask:mask
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        window.releasedWhenClosed = NO;
        window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
        GtkWidget *gtkWindow = [window _gtkWindowWidget], *bar = gtk_header_bar_new();
        gtk_widget_set_visible(bar, TRUE);
        gtk_window_set_titlebar(GTK_WINDOW(gtkWindow), bar);
        [window makeKeyAndOrderFront:nil];
        pump();
        ASSERT_TRUE(_cr_gtk_height(bar) > 10); /* there is one */
        ASSERT_CONTENT_SIZE(window, 400, 200);
        ASSERT_DOUBLE_EQ(window.frame.size.width, 400.0, 0.5);

        [window setContentSize:NSMakeSize(460, 260)];
        pump();
        ASSERT_CONTENT_SIZE(window, 460, 260);
        [window setFrame:window.frame display:YES];
        pump();
        ASSERT_CONTENT_SIZE(window, 460, 260);
        [window orderOut:nil];
        pump();
        [window makeKeyAndOrderFront:nil];
        pump();
        ASSERT_CONTENT_SIZE(window, 460, 260);

        if (resizable) {
            window.minSize = NSMakeSize(500, 300);
            pump();
            ASSERT_WINDOW_SIZE(window, 500.0, 300.0);
        }
        [window close];
        pump();
    }
}
#endif

/* The toolbar takes its height from the window as before, on top of the content the user made room for */
static void test_window_with_a_toolbar_keeps_the_users_size(void) {
    close_shown_windows();
    NSWindow *window = show_resizable_window(480, 270);
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"UserSizeTest"];
    window.toolbar = toolbar;
    pump();
    user_resizes(window, 640, 400);
    ASSERT_WINDOW_SIZE(window, 640.0, 400.0);
    CGFloat content = window.contentView.frame.size.height;
    toolbar.visible = NO;
    pump();
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.height, content, 1.0);
    ASSERT_DOUBLE_EQ(window.frame.size.width, 640.0, 1.0);
    toolbar.visible = YES;
    pump();
    ASSERT_WINDOW_SIZE(window, 640.0, 400.0);
    [window close];
    pump();
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_WINDOW_SIZE(window, 640.0, 400.0);
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.height, content, 1.0);
    [window close];
    pump();
}

/* --- Modal sessions --- */

static void test_run_modal_returns_the_code(void) {
    NSWindow *window = new_window(200, 100);
    __block BOOL ran = NO, wasModal = NO, wasVisible = NO;
    NSInteger result = run_modal(window, ^{
        ran = YES;
        wasModal = NSApp.modalWindow == window;
        wasVisible = window.isVisible;
        [NSApp stopModalWithCode:42];
    });
    ASSERT_TRUE(ran);
    ASSERT_TRUE(wasModal);
    ASSERT_TRUE(wasVisible);
    ASSERT_EQ(result, 42);
    ASSERT_TRUE(NSApp.modalWindow == nil);
    ASSERT_EQ(run_modal(window, ^{ [NSApp stopModal]; }), NSModalResponseStop);
    ASSERT_EQ(run_modal(window, ^{ [NSApp abortModal]; }), NSModalResponseAbort);
    [window close];
    pump();
}

static void test_stop_without_a_session_is_ignored(void) {
    NSWindow *window = new_window(200, 100);
    [NSApp stopModalWithCode:7];
    [NSApp abortModal];
    ASSERT_EQ(run_modal(window, ^{ [NSApp stopModalWithCode:8]; }), 8);
    [window close];
    pump();
}

static void test_modal_session_blocks_the_other_windows(void) {
    NSWindow *other = show_window(100, 100);
    NSWindow *window = show_window(200, 100);
    CRModalTestView *otherView = (CRModalTestView *)other.contentView;
    CRModalTestView *view = (CRModalTestView *)window.contentView;
    __block NSWindow *later, *sheet;
    __block BOOL otherBlocked, ownBlocked, laterBlocked, sheetBlocked, parentBlocked, nativeBlocked, nativeOwn;
    __block int otherKeys, ownKeys;
    run_modal(window, ^{
        later = show_window(60, 60);
        sheet = new_window(120, 60);
        [window beginSheet:sheet completionHandler:nil];
        pump();
        sheetBlocked = blocked(sheet);
        [window endSheet:sheet];
        pump();
        otherBlocked = blocked(other);
        ownBlocked = blocked(window);
        laterBlocked = blocked(later);
#ifdef _WIN32
        nativeBlocked = !IsWindowEnabled(_cr_win32_window_hwnd(other)) &&
                        !IsWindowEnabled(_cr_win32_window_hwnd(later));
        nativeOwn = IsWindowEnabled(_cr_win32_window_hwnd(window)) != 0;
        PostMessageW(_cr_win32_window_hwnd(other), WM_CLOSE, 0, 0);
        pump();
        parentBlocked = other.isVisible;
#else
        nativeBlocked = nativeOwn = YES;
        parentBlocked = YES;
#endif
        press_key(other);
        otherKeys = otherView->keys;
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:view];
        pump();
        press_key(window);
        ownKeys = view->keys;
        [NSApp stopModal];
    });
    ASSERT_TRUE(otherBlocked);
    ASSERT_TRUE(!ownBlocked);
    ASSERT_TRUE(laterBlocked);
    ASSERT_TRUE(!sheetBlocked);
    ASSERT_TRUE(nativeBlocked);
    ASSERT_TRUE(nativeOwn);
    ASSERT_TRUE(parentBlocked); /* the close button of a blocked window does nothing */
    ASSERT_EQ(otherKeys, 0);
    ASSERT_EQ(ownKeys, can_press_keys() ? 1 : 0);
    /* afterwards all of them take input again */
    ASSERT_TRUE(!blocked(other) && !blocked(later) && !blocked(window));
#ifdef _WIN32
    ASSERT_TRUE(IsWindowEnabled(_cr_win32_window_hwnd(other)) && IsWindowEnabled(_cr_win32_window_hwnd(later)));
#endif
    [other makeKeyAndOrderFront:nil];
    [other makeFirstResponder:otherView];
    pump();
    press_key(other);
    ASSERT_EQ(otherView->keys, can_press_keys() ? 1 : 0);
    [later close];
    [other close];
    [window close];
    pump();
}

/* A stop which comes from the main dispatch queue ends the session too */
static void test_stop_from_the_main_queue(void) {
    NSWindow *window = new_window(200, 100);
    ASSERT_EQ(run_modal(window, ^{
                  dispatch_async(dispatch_get_main_queue(), ^{ [NSApp stopModalWithCode:9]; });
              }),
              9);
    [window close];
    pump();
}

static void test_modal_sessions_nest(void) {
    NSWindow *other = show_window(100, 100);
    NSWindow *outer = new_window(200, 100), *inner = new_window(150, 80);
    __block NSInteger innerResult = 0;
    __block BOOL outerBlockedInside, outerBlockedAfter, otherBlockedAfter;
    NSInteger outerResult = run_modal(outer, ^{
        innerResult = run_modal(inner, ^{
            outerBlockedInside = blocked(outer);
            [NSApp stopModalWithCode:2];
        });
        outerBlockedAfter = blocked(outer);
        otherBlockedAfter = blocked(other);
        [NSApp stopModalWithCode:1];
    });
    ASSERT_EQ(innerResult, 2);
    ASSERT_EQ(outerResult, 1);
    ASSERT_TRUE(outerBlockedInside);
    ASSERT_TRUE(!outerBlockedAfter);
    ASSERT_TRUE(otherBlockedAfter);
    ASSERT_TRUE(!blocked(other));
    [inner close];
    [outer close];
    [other close];
    pump();
}

/* As in AppKit, a timer of the default mode (scheduledTimer...) does not fire in a modal session: it fires once when
   the session ends. One added for the common modes or the modal panel mode fires in it. */
static void test_default_mode_timers_wait_for_the_end_of_a_session(void) {
    NSWindow *window = new_window(200, 100);
    __block int repeating = 0, once = 0, common = 0, modal = 0;
    NSTimer *repeatingTimer = [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *t) {
        (void)t;
        repeating++;
    }];
    NSTimer *onceTimer = [NSTimer scheduledTimerWithTimeInterval:0.03 repeats:NO block:^(NSTimer *t) {
        (void)t;
        once++;
    }];
    NSTimer *commonTimer = [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *t) {
        (void)t;
        common++;
    }];
    [[NSRunLoop currentRunLoop] addTimer:commonTimer forMode:NSRunLoopCommonModes];
    NSTimer *modalTimer = [NSTimer timerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *t) {
        (void)t;
        modal++;
    }];
    [[NSRunLoop currentRunLoop] addTimer:modalTimer forMode:NSModalPanelRunLoopMode];
    __block int repeatingInside = -1, onceInside = -1, commonInside = -1, modalInside = -1;
    run_modal(window, ^{
        repeatingInside = repeating;
        onceInside = once;
        commonInside = common;
        modalInside = modal;
        [NSApp stopModal];
    });
    BOOL onceValidAfterSession = onceTimer.valid;
    pump();
    ASSERT_EQ(repeatingInside, 0);
    ASSERT_EQ(onceInside, 0);
    ASSERT_TRUE(commonInside > 0);
    ASSERT_TRUE(modalInside > 0);
    /* when the session is over: the held timers fire, the one which does not repeat once, and is done */
    ASSERT_TRUE(onceValidAfterSession);
    ASSERT_EQ(once, 1);
    ASSERT_TRUE(!onceTimer.valid);
    ASSERT_TRUE(repeating >= 1);
    int before = repeating;
    pump();
    pump();
    ASSERT_TRUE(repeating > before); /* and it keeps its schedule */
    [repeatingTimer invalidate];
    [commonTimer invalidate];
    [modalTimer invalidate];
    [window close];
    pump();
}

/* -fire calls the timer now; one which does not repeat is done then */
static void test_timer_fire(void) {
    __block int fired = 0;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:60 repeats:NO block:^(NSTimer *t) {
        (void)t;
        fired++;
    }];
    [timer fire];
    ASSERT_EQ(fired, 1);
    ASSERT_TRUE(!timer.valid);
    NSTimer *repeating = [NSTimer scheduledTimerWithTimeInterval:60 repeats:YES block:^(NSTimer *t) {
        (void)t;
        fired++;
    }];
    [repeating fire];
    ASSERT_EQ(fired, 2);
    ASSERT_TRUE(repeating.valid);
    [repeating invalidate];
}

static int g_timer_targets;

@interface CRTimerTestTarget : NSObject {
@public
    int fired;
    void (^onFire)(NSTimer *);
}
@end

@implementation CRTimerTestTarget
- (instancetype)init {
    self = [super init];
    if (self) g_timer_targets++;
    return self;
}
- (void)dealloc { g_timer_targets--; }
- (void)tick:(NSTimer *)timer {
    fired++;
    if (onFire) onFire(timer);
}
@end

/* Runs the main loop until the condition holds, or 5 seconds */
static BOOL pump_until(BOOL (^done)(void)) {
    NSDate *start = [NSDate date];
    while (!done()) {
        if (-start.timeIntervalSinceNow > 5) return NO;
        @autoreleasepool {
            pump();
        }
    }
    return YES;
}

/* As on macOS a timer retains its target, the user info and the block until it is invalidated, or has fired if it does
   not repeat; whether it is in the run loop or not */
static void test_timer_retains_its_target_while_valid(void) {
    ASSERT_EQ(g_timer_targets, 0);
    NSTimer *once, *repeating, *waiting, *block;
    __weak CRTimerTestTarget *weakTarget = nil;
    @autoreleasepool {
        CRTimerTestTarget *target = [[CRTimerTestTarget alloc] init];
        weakTarget = target;
        repeating = [NSTimer scheduledTimerWithTimeInterval:0.02 target:target selector:@selector(tick:)
                                                   userInfo:[[CRTimerTestTarget alloc] init] repeats:YES];
    }
    ASSERT_EQ(g_timer_targets, 2);
    BOOL firedTwice = pump_until(^BOOL {
        CRTimerTestTarget *target = weakTarget;
        return target && target->fired >= 2;
    });
    ASSERT_TRUE(firedTwice);
    @autoreleasepool {
        [repeating invalidate];
    }
    ASSERT_EQ(g_timer_targets, 0);

    @autoreleasepool {
        once = [NSTimer scheduledTimerWithTimeInterval:0.02 target:[[CRTimerTestTarget alloc] init] selector:@selector(tick:)
                                              userInfo:[[CRTimerTestTarget alloc] init] repeats:NO];
    }
    ASSERT_EQ(g_timer_targets, 2);
    ASSERT_TRUE(pump_until(^BOOL { return !once.valid; }));
    ASSERT_EQ(g_timer_targets, 0);

    @autoreleasepool {
        waiting = [NSTimer timerWithTimeInterval:0.02 target:[[CRTimerTestTarget alloc] init] selector:@selector(tick:)
                                        userInfo:nil repeats:NO];
        CRTimerTestTarget *captured = [[CRTimerTestTarget alloc] init];
        block = [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:NO block:^(NSTimer *t) {
            (void)t;
            captured->fired++;
        }];
    }
    ASSERT_EQ(g_timer_targets, 2);
    ASSERT_TRUE(pump_until(^BOOL { return !block.valid; }));
    ASSERT_EQ(g_timer_targets, 1);
    @autoreleasepool {
        [waiting invalidate];
    }
    ASSERT_EQ(g_timer_targets, 0);

    /* a timer which nobody else holds: its target invalidates it, both go */
    @autoreleasepool {
        CRTimerTestTarget *target = [[CRTimerTestTarget alloc] init];
        target->onFire = ^(NSTimer *t) { [t invalidate]; };
        [NSTimer scheduledTimerWithTimeInterval:0.02 target:target selector:@selector(tick:) userInfo:nil repeats:YES];
    }
    ASSERT_EQ(g_timer_targets, 1);
    ASSERT_TRUE(pump_until(^BOOL { return g_timer_targets == 0; }));
}

/* (the values are those of macOS 27) */
static void test_timer_fire_date_and_interval(void) {
    CRTimerTestTarget *target = [[CRTimerTestTarget alloc] init];
    NSRunLoop *loop = [NSRunLoop currentRunLoop];
    NSTimer *once = [NSTimer timerWithTimeInterval:3 target:target selector:@selector(tick:) userInfo:nil repeats:NO];
    ASSERT_DOUBLE_EQ(once.timeInterval, 0, 0);
    ASSERT_DOUBLE_EQ(once.fireDate.timeIntervalSinceNow, 3, 1);
    ASSERT_DOUBLE_EQ([NSTimer timerWithTimeInterval:3 target:target selector:@selector(tick:) userInfo:nil repeats:YES].timeInterval,
                     3, 0);
    ASSERT_DOUBLE_EQ([NSTimer timerWithTimeInterval:0 repeats:YES block:^(NSTimer *t) { (void)t; }].timeInterval, 0.0001, 0);

    /* a date which has passed: at once, then after the interval */
    NSTimer *timer = [[NSTimer alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:-100]
                                              interval:60
                                                target:target
                                              selector:@selector(tick:)
                                              userInfo:@"info"
                                               repeats:YES];
    ASSERT_DOUBLE_EQ(timer.fireDate.timeIntervalSinceNow, -100, 1);
    ASSERT_TRUE([timer.userInfo isEqual:@"info"]);
    pump();
    ASSERT_EQ(target->fired, 0); /* not in the run loop yet */
    [loop addTimer:timer forMode:NSDefaultRunLoopMode];
    ASSERT_TRUE(pump_until(^BOOL { return target->fired > 0; }));
    pump();
    ASSERT_EQ(target->fired, 1);
    ASSERT_DOUBLE_EQ(timer.fireDate.timeIntervalSinceNow, 60, 6);

    /* -fire leaves the date alone */
    NSTimeInterval before = timer.fireDate.timeIntervalSinceReferenceDate;
    [timer fire];
    ASSERT_EQ(target->fired, 2);
    ASSERT_DOUBLE_EQ(timer.fireDate.timeIntervalSinceReferenceDate, before, 0.001);

    /* the date can be set while the timer waits, to an earlier one and to one which never comes */
    timer.fireDate = [NSDate distantPast];
    ASSERT_TRUE(pump_until(^BOOL { return target->fired > 2; }));
    ASSERT_EQ(target->fired, 3);
    timer.fireDate = [NSDate dateWithTimeIntervalSinceNow:0.05];
    timer.fireDate = [NSDate distantFuture];
    for (int i = 0; i < 4; i++) pump_for_a_while();
    ASSERT_EQ(target->fired, 3);
    ASSERT_TRUE(timer.valid);

    /* in the call the date is the one which has come; one which is set there counts */
    __block NSTimeInterval inside = 0;
    target->onFire = ^(NSTimer *t) {
        inside = t.fireDate.timeIntervalSinceReferenceDate;
        t.fireDate = [NSDate dateWithTimeIntervalSinceNow:1000];
    };
    NSDate *soon = [NSDate dateWithTimeIntervalSinceNow:0.05];
    timer.fireDate = soon;
    ASSERT_TRUE(pump_until(^BOOL { return target->fired > 3; }));
    ASSERT_DOUBLE_EQ(inside, soon.timeIntervalSinceReferenceDate, 0.001);
    ASSERT_DOUBLE_EQ(timer.fireDate.timeIntervalSinceNow, 1000, 10);

    /* an invalid timer has the reference date, whatever is set */
    [timer invalidate];
    timer.fireDate = [NSDate dateWithTimeIntervalSinceNow:1];
    ASSERT_DOUBLE_EQ(timer.fireDate.timeIntervalSinceReferenceDate, 0, 0);
    ASSERT_DOUBLE_EQ(timer.timeInterval, 60, 0);

    /* a timer which does not repeat has ended after its call, also when that sets a date */
    target->fired = 0;
    [loop addTimer:once forMode:NSDefaultRunLoopMode];
    once.fireDate = [NSDate dateWithTimeIntervalSinceNow:0.02];
    ASSERT_TRUE(pump_until(^BOOL { return target->fired > 0; }));
    ASSERT_TRUE(!once.valid);
    target->onFire = nil;

    __block int calls = 0;
    NSTimer *block = [[NSTimer alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:0.02]
                                              interval:5
                                               repeats:NO
                                                 block:^(NSTimer *t) {
        (void)t;
        calls++;
    }];
    ASSERT_DOUBLE_EQ(block.timeInterval, 0, 0);
    [loop addTimer:block forMode:NSRunLoopCommonModes];
    ASSERT_TRUE(pump_until(^BOOL { return calls > 0; }));
    ASSERT_TRUE(!block.valid);
}

/* As in AppKit, a timer which was added only for the modal panel mode does not fire outside of a session: one which is
   overdue fires once when a session begins, and it is quiet again after the session */
static void test_modal_mode_timers_wait_for_a_session(void) {
    NSWindow *window = new_window(200, 100);
    CRTimerTestTarget *once = [[CRTimerTestTarget alloc] init], *repeating = [[CRTimerTestTarget alloc] init];
    CRTimerTestTarget *slow = [[CRTimerTestTarget alloc] init];
    NSTimer *onceTimer = [NSTimer timerWithTimeInterval:0.02 target:once selector:@selector(tick:) userInfo:nil repeats:NO];
    NSTimer *repeatingTimer = [NSTimer timerWithTimeInterval:0.02 target:repeating selector:@selector(tick:) userInfo:nil
                                                     repeats:YES];
    NSTimer *slowTimer = [NSTimer timerWithTimeInterval:1000 target:slow selector:@selector(tick:) userInfo:nil repeats:YES];
    slowTimer.fireDate = [NSDate dateWithTimeIntervalSinceNow:0.02];
    for (NSTimer *timer in @[ onceTimer, repeatingTimer, slowTimer ]) {
        [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSModalPanelRunLoopMode];
    }
    for (int i = 0; i < 3; i++) pump_for_a_while();
    ASSERT_EQ(once->fired, 0);
    ASSERT_EQ(repeating->fired, 0);
    ASSERT_EQ(slow->fired, 0);
    ASSERT_TRUE(onceTimer.valid);
    __block int onceInside = -1, repeatingInside = -1, slowInside = -1;
    run_modal(window, ^{
        onceInside = once->fired;
        repeatingInside = repeating->fired;
        slowInside = slow->fired;
        [NSApp stopModal];
    });
    int afterSession = repeating->fired;
    for (int i = 0; i < 3; i++) pump_for_a_while();
    ASSERT_EQ(onceInside, 1);
    ASSERT_TRUE(!onceTimer.valid);
    ASSERT_TRUE(repeatingInside > 1);
    ASSERT_EQ(slowInside, 1);
    ASSERT_EQ(repeating->fired, afterSession);

    /* added for the default mode too, it goes on at once */
    [[NSRunLoop currentRunLoop] addTimer:repeatingTimer forMode:NSDefaultRunLoopMode];
    ASSERT_TRUE(pump_until(^BOOL { return repeating->fired > afterSession + 1; }));

    /* one which waits for a session can be invalidated */
    [repeatingTimer invalidate];
    [slowTimer invalidate];
    CRTimerTestTarget *never = [[CRTimerTestTarget alloc] init];
    NSTimer *neverTimer = [NSTimer timerWithTimeInterval:0.02 target:never selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop currentRunLoop] addTimer:neverTimer forMode:NSModalPanelRunLoopMode];
    pump_for_a_while();
    [neverTimer invalidate];
    run_modal(window, ^{ [NSApp stopModal]; });
    pump();
    ASSERT_EQ(never->fired, 0);
    [window close];
    pump();
}

/* A view which follows the mouse in a loop of its own, or leaves it to mouseDragged: and mouseUp: */
@interface CRTrackingLoopView : NSView {
@public
    BOOL loops;
    int ups;
}
@end

@implementation CRTrackingLoopView
- (void)mouseDown:(NSEvent *)event {
    (void)event;
    while (loops) {
        NSEvent *next = [self.window nextEventMatchingMask:NSEventMaskLeftMouseUp | NSEventMaskLeftMouseDragged];
        if (next.type != NSEventTypeLeftMouseUp) continue;
        ups++;
        break;
    }
}
- (void)mouseUp:(NSEvent *)event {
    (void)event;
    ups++;
}
@end

/* As in AppKit, a timer which was added only for the event tracking mode fires while the mouse is tracked, not before
   or after, in a modal session neither: one which is overdue fires once when that begins */
static void test_tracking_mode_timers_wait_for_the_mouse(void) {
    NSWindow *window = new_window(200, 100);
    CRTrackingLoopView *view = [[CRTrackingLoopView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    NSButton *button = [NSButton buttonWithTitle:@"b" target:nil action:nil];
    button.frame = NSMakeRect(100, 0, 100, 40);
    [window.contentView addSubview:view];
    [window.contentView addSubview:button];
    [window makeKeyAndOrderFront:nil];
    CRTimerTestTarget *once = [[CRTimerTestTarget alloc] init], *repeating = [[CRTimerTestTarget alloc] init];
    NSTimer *onceTimer = [NSTimer timerWithTimeInterval:0.02 target:once selector:@selector(tick:) userInfo:nil repeats:NO];
    NSTimer *repeatingTimer = [NSTimer timerWithTimeInterval:0.02 target:repeating selector:@selector(tick:) userInfo:nil
                                                     repeats:YES];
    [[NSRunLoop currentRunLoop] addTimer:onceTimer forMode:NSEventTrackingRunLoopMode];
    [[NSRunLoop currentRunLoop] addTimer:repeatingTimer forMode:NSEventTrackingRunLoopMode];
    for (int i = 0; i < 3; i++) pump_for_a_while();
    int idle = repeating->fired;
    BOOL waits = onceTimer.valid;

    /* a view which gets its events from the ordinary loop is not tracked */
    NSPoint at = NSMakePoint(50, 50);
    _CRViewMouseDown(view, CRButtonPrimary, 1, 0, at);
    for (int i = 0; i < 3; i++) pump_for_a_while();
    _CRViewMouseUp(view, CRButtonPrimary, 1, 0, at);
    int pressed = repeating->fired;

    /* its own loop is */
    view->loops = YES;
    after(0.3, ^{ _CRViewMouseUp(view, CRButtonPrimary, 1, 0, at); });
    _CRViewMouseDown(view, CRButtonPrimary, 1, 0, at);
    int inLoop = repeating->fired, onceInLoop = once->fired;
    for (int i = 0; i < 3; i++) pump_for_a_while();
    int afterLoop = repeating->fired;

    __block int inSession = -1;
    run_modal(window, ^{
        inSession = repeating->fired;
        [NSApp stopModal];
    });

    /* a button held is, one which is disabled is not */
    NSPoint onButton = NSMakePoint(150, 20);
    int before = repeating->fired;
    button.enabled = NO;
    _CRViewMouseDown(button, CRButtonPrimary, 1, 0, onButton);
    for (int i = 0; i < 3; i++) pump_for_a_while();
    _CRViewMouseUp(button, CRButtonPrimary, 1, 0, onButton);
    int onDisabled = repeating->fired;
    button.enabled = YES;
    _CRViewMouseDown(button, CRButtonPrimary, 1, 0, onButton);
    BOOL firesOnButton = pump_until(^BOOL { return repeating->fired > onDisabled + 1; });
    _CRViewMouseUp(button, CRButtonPrimary, 1, 0, onButton);
    int released = repeating->fired;
    for (int i = 0; i < 3; i++) pump_for_a_while();
    int afterButton = repeating->fired;

    /* an open menu tracks the mouse as well (told as a backend does it) */
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"m"];
    _CRMenuWillOpen(menu);
    BOOL firesInMenu = pump_until(^BOOL { return repeating->fired > released + 1; });
    _CRMenuDidClose(menu);
    int closed = repeating->fired;
    for (int i = 0; i < 3; i++) pump_for_a_while();
    int afterMenu = repeating->fired;

    /* added for the default mode too, it goes on at once */
    [[NSRunLoop currentRunLoop] addTimer:repeatingTimer forMode:NSDefaultRunLoopMode];
    BOOL goesOn = pump_until(^BOOL { return repeating->fired > afterMenu + 1; });
    [repeatingTimer invalidate];
    [onceTimer invalidate];
    [window close];
    pump();

    ASSERT_EQ(idle, 0);
    ASSERT_TRUE(waits);
    ASSERT_EQ(pressed, 0);
    ASSERT_EQ(view->ups, 2);
    ASSERT_TRUE(inLoop > 1);
    ASSERT_EQ(onceInLoop, 1);
    ASSERT_EQ(once->fired, 1);
    ASSERT_EQ(afterLoop, inLoop);
    ASSERT_EQ(inSession, afterLoop);
    ASSERT_EQ(onDisabled, before);
    ASSERT_TRUE(firesOnButton);
    ASSERT_EQ(afterButton, released);
    ASSERT_TRUE(firesInMenu);
    ASSERT_EQ(afterMenu, closed);
    ASSERT_TRUE(goesOn);
}

/* A repeating timer for each run loop mode, and what fired since the last look */
enum { TimerDefault, TimerCommon, TimerTracking, TimerModal, TimerInvented, TimerModes };

@interface CRModeTimers : NSObject {
@public
    NSArray<CRTimerTestTarget *> *targets;
    NSArray<NSTimer *> *timers;
}
@end

@implementation CRModeTimers
- (instancetype)init {
    self = [super init];
    if (self) {
        NSArray<NSString *> *modes = @[ NSDefaultRunLoopMode, NSRunLoopCommonModes, NSEventTrackingRunLoopMode,
                                        NSModalPanelRunLoopMode, @"TestInventedMode" ];
        NSMutableArray *newTargets = [NSMutableArray array], *newTimers = [NSMutableArray array];
        for (NSString *mode in modes) {
            CRTimerTestTarget *target = [[CRTimerTestTarget alloc] init];
            NSTimer *timer = [NSTimer timerWithTimeInterval:0.02 target:target selector:@selector(tick:) userInfo:nil repeats:YES];
            [[NSRunLoop currentRunLoop] addTimer:timer forMode:mode];
            [newTargets addObject:target];
            [newTimers addObject:timer];
        }
        targets = newTargets;
        timers = newTimers;
    }
    return self;
}
- (void)reset {
    for (CRTimerTestTarget *target in targets) target->fired = 0;
}
/* Which timers fired since -reset, one letter for each: d(efault), c(ommon), t(racking), m(odal), i(nvented) */
- (NSString *)fired {
    NSMutableString *letters = [NSMutableString string];
    for (int i = 0; i < TimerModes; i++) {
        if (targets[(NSUInteger)i]->fired > 0) [letters appendFormat:@"%c", "dctmi"[i]];
    }
    return letters;
}
- (NSString *)firedWhilePumping {
    pump_for_a_while(); /* (what was overdue) */
    [self reset];
    for (int i = 0; i < 4; i++) pump_for_a_while();
    return [self fired];
}
- (void)invalidate {
    for (NSTimer *timer in timers) [timer invalidate];
}
@end

@interface CRPressTestRows : NSObject <NSTableViewDataSource>
@end

@implementation CRPressTestRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return 3;
}
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)tableView;
    (void)column;
    (void)row;
    return @"row";
}
@end

@interface CRPressTestSlider : NSSlider
@end

@implementation CRPressTestSlider
- (void)mouseDown:(NSEvent *)event {
    [super mouseDown:event];
}
@end

/* As measured on macOS 27: timers of the default mode wait while a loop of the program or a menu tracks the mouse, or it
   is held on a table, and go on while it is held on a slider, unless its class overrides mouseDown: */
static void test_default_mode_timers_wait_while_the_mouse_is_tracked(void) {
    NSWindow *window = new_window(200, 200);
    CRTrackingLoopView *view = [[CRTrackingLoopView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    view->loops = YES;
    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(100, 0, 100, 30)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 100, 200, 100)];
    CRPressTestRows *rows = [[CRPressTestRows alloc] init];
    [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"c"]];
    table.dataSource = rows;
    CRPressTestSlider *ownSlider = [[CRPressTestSlider alloc] initWithFrame:NSMakeRect(100, 30, 100, 30)];
    for (NSView *each in @[ view, slider, ownSlider, table ])[window.contentView addSubview:each];
    [window makeKeyAndOrderFront:nil];
    pump();
    CRModeTimers *t = [[CRModeTimers alloc] init];
    NSString *idle = [t firedWhilePumping];

    __block NSString *inLoop = nil;
    NSPoint at = NSMakePoint(50, 50), onTable = NSMakePoint(50, 150);
    CRTimerTestTarget *once = [[CRTimerTestTarget alloc] init];
    after(0.05, ^{ [t reset]; });
    after(0.3, ^{
        inLoop = [t fired];
        _CRViewMouseUp(view, CRButtonPrimary, 1, 0, at);
    });
    [NSTimer scheduledTimerWithTimeInterval:0.02 target:once selector:@selector(tick:) userInfo:nil repeats:NO];
    _CRViewMouseDown(view, CRButtonPrimary, 1, 0, at);
    int onceInLoop = once->fired;
    NSString *afterLoop = [t firedWhilePumping];
    int onceAfter = once->fired;

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"m"];
    _CRMenuWillOpen(menu);
    NSString *inMenu = [t firedWhilePumping];
    _CRMenuDidClose(menu);
    NSString *afterMenu = [t firedWhilePumping];

    _CRViewMouseDown(table, CRButtonPrimary, 1, 0, onTable);
    NSString *onRow = [t firedWhilePumping];
    _CRViewMouseUp(table, CRButtonPrimary, 1, 0, onTable);
    NSString *afterRow = [t firedWhilePumping];

    _CRViewMouseDown(slider, CRButtonPrimary, 1, 0, NSMakePoint(150, 15));
    BOOL goesOnWithSlider = [[t firedWhilePumping] hasPrefix:@"dc"];
    _CRViewMouseUp(slider, CRButtonPrimary, 1, 0, NSMakePoint(150, 15));
    _CRViewMouseDown(ownSlider, CRButtonPrimary, 1, 0, NSMakePoint(150, 45));
    NSString *onOwnSlider = [t firedWhilePumping];
    _CRViewMouseUp(ownSlider, CRButtonPrimary, 1, 0, NSMakePoint(150, 45));

    /* the inner loop counts: a menu in a session, a session which was started while the program tracks the mouse */
    __block NSString *menuInSession = nil, *sessionInLoop = nil;
    run_modal(window, ^{
        _CRMenuWillOpen(menu);
        menuInSession = [t firedWhilePumping];
        _CRMenuDidClose(menu);
        [NSApp stopModal];
    });
    after(0.05, ^{
        run_modal(window, ^{
            sessionInLoop = [t firedWhilePumping];
            [NSApp stopModal];
        });
        _CRViewMouseUp(view, CRButtonPrimary, 1, 0, at);
    });
    _CRViewMouseDown(view, CRButtonPrimary, 1, 0, at);

    /* a dragging session takes the pointer from the table */
    _CRViewMouseDown(table, CRButtonPrimary, 1, 0, onTable);
    _CRTrackingDragBegins();
    NSString *dragged = [t firedWhilePumping];
    _CRViewMouseUp(table, CRButtonPrimary, 1, 0, onTable);

    /* no release comes when the window is closed */
    _CRViewMouseDown(table, CRButtonPrimary, 1, 0, onTable);
    [window close];
    NSString *closed = [t firedWhilePumping];
    _CRViewMouseUp(table, CRButtonPrimary, 1, 0, onTable);
    [t invalidate];
    pump();

    ASSERT_STR_EQ(idle.UTF8String, "dc");
    ASSERT_STR_EQ(inLoop.UTF8String, "ct");
    ASSERT_EQ(onceInLoop, 0);
    ASSERT_STR_EQ(afterLoop.UTF8String, "dc");
    ASSERT_EQ(onceAfter, 1);
    ASSERT_STR_EQ(inMenu.UTF8String, "ct");
    ASSERT_STR_EQ(afterMenu.UTF8String, "dc");
    ASSERT_STR_EQ(onRow.UTF8String, "ct");
    ASSERT_STR_EQ(afterRow.UTF8String, "dc");
    ASSERT_TRUE(goesOnWithSlider);
    ASSERT_STR_EQ(onOwnSlider.UTF8String, "ct");
    ASSERT_STR_EQ(menuInSession.UTF8String, "ct");
    ASSERT_STR_EQ(sessionInLoop.UTF8String, "cm");
    ASSERT_STR_EQ(dragged.UTF8String, "dct"); /* (the button is still down) */
    ASSERT_STR_EQ(closed.UTF8String, "dct");
}

/* A press on a cell is the table's, also when the backend gives it to the text of the cell; a modal session which begins
   meanwhile (a double click opens a panel) may take the release away */
static void test_default_mode_timers_wait_while_a_cell_is_pressed(void) {
    NSWindow *window = new_window(200, 200);
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    CRPressTestRows *rows = [[CRPressTestRows alloc] init];
    [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"c"]];
    table.dataSource = rows;
    [window.contentView addSubview:table];
    [window makeKeyAndOrderFront:nil];
    pump();
    NSView *cell = [table viewAtColumn:0 row:1 makeIfNecessary:YES];
    NSPoint at = [cell convertPoint:NSMakePoint(NSMidX(cell.bounds), NSMidY(cell.bounds)) toView:nil];
    CRModeTimers *t = [[CRModeTimers alloc] init];
    _CRViewMouseDown(cell, CRButtonPrimary, 1, 0, at);
    NSInteger selected = table.selectedRow;
    NSString *held = [t firedWhilePumping];
    _CRViewMouseUp(cell, CRButtonPrimary, 1, 0, at);
    NSString *released = [t firedWhilePumping];

    _CRViewMouseDown(cell, CRButtonPrimary, 1, 0, at);
    run_modal(window, ^{ [NSApp stopModal]; });
    BOOL goesOn = [[t firedWhilePumping] hasPrefix:@"dc"]; /* (no release came) */
    _CRViewMouseUp(cell, CRButtonPrimary, 1, 0, at);
    [t invalidate];
    [window close];
    pump();
    ASSERT_TRUE(cell != nil);
    ASSERT_EQ(selected, 1);
    ASSERT_STR_EQ(held.UTF8String, "ct");
    ASSERT_STR_EQ(released.UTF8String, "dc");
    ASSERT_TRUE(goesOn);
}

/* The same with a context menu which is really open */
static void test_default_mode_timers_wait_while_a_context_menu_is_open(void) {
    NSWindow *window = new_window(300, 200);
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];
    [menu addItemWithTitle:@"Item" action:@selector(terminate:) keyEquivalent:@""];
    CRModeTimers *t = [[CRModeTimers alloc] init];
    __block NSString *open = nil;
    after(0.4, ^{ [t reset]; });
    after(0.9, ^{
        open = [t fired];
#ifdef _WIN32
        EndMenu();
#else
        GtkWidget *shown = _cr_gtk_test_find([view _gtkWidget], _CR_TEST_CONTEXT_MENU);
        if (shown) _cr_gtk_test_popover_popdown(shown);
#endif
    });
    [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:view];
    NSString *closed = [t firedWhilePumping];
    [t invalidate];
    [window close];
    pump();
    ASSERT_STR_EQ(open.UTF8String, "ct");
    ASSERT_STR_EQ(closed.UTF8String, "dc");
}

/* As on macOS, a timer which was added only for a mode of the program's own does not fire in the modes AppKit runs in; it
   stays valid, and fires once it was added for one of those */
static void test_timers_of_an_invented_mode_do_not_fire(void) {
    NSWindow *window = new_window(200, 100);
    CRTimerTestTarget *target = [[CRTimerTestTarget alloc] init];
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.02 target:target selector:@selector(tick:) userInfo:nil repeats:NO];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:@"TestInventedMode"];
    for (int i = 0; i < 3; i++) pump_for_a_while();
    run_modal(window, ^{ [NSApp stopModal]; });
    int before = target->fired;
    BOOL waits = timer.valid;
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSDefaultRunLoopMode];
    BOOL fires = pump_until(^BOOL { return target->fired > 0; });
    pump();
    BOOL over = !timer.valid;
    [window close];
    pump();
    ASSERT_EQ(before, 0);
    ASSERT_TRUE(waits);
    ASSERT_TRUE(fires);
    ASSERT_EQ(target->fired, 1);
    ASSERT_TRUE(over);
}

/* A live scroll ends in a modal session too */
@interface NSScrollView (CRModalTest)
- (void)_crUserScrolled;
@end

static void test_live_scroll_ends_in_a_modal_session(void) {
    NSWindow *window = new_window(200, 100);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    [window.contentView addSubview:scroll];
    __block int endedInside = -1;
    CRTimerTestTarget *observer = [[CRTimerTestTarget alloc] init]; /* (it counts the notifications) */
    [NSNotificationCenter.defaultCenter addObserver:observer selector:@selector(tick:)
                                               name:NSScrollViewDidEndLiveScrollNotification object:scroll];
    run_modal(window, ^{
        [scroll _crUserScrolled];
        after(0.4, ^{
            endedInside = observer->fired;
            [NSApp stopModal];
        });
    });
    [NSNotificationCenter.defaultCenter removeObserver:observer];
    [window close];
    pump();
    ASSERT_EQ(endedInside, 1);
}

/* As measured on macOS: blocks of the main queue run in a modal session and while an alert is open, also those of
   dispatch_after; but not when a block of that queue started the session, since the queue runs one block at a time */
static void test_main_queue_in_modal_sessions(void) {
    for (int alert = 0; alert < 2; alert++) {
        for (int fromQueue = 0; fromQueue < 2; fromQueue++) {
            NSWindow *window = new_window(200, 100);
            __block int queued = 0, queuedInside = -1, late = 0, lateInside = -1;
            __block BOOL over = NO, stayed = NO;
            void (^inside)(void) = ^{
                queuedInside = queued;
                lateInside = late;
            };
            void (^session)(void) = ^{
                after(0.02, ^{
                    dispatch_async(dispatch_get_main_queue(), ^{ queued++; });
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ late++; });
                });
                if (alert) {
                    NSAlert *question = [[NSAlert alloc] init];
                    question.messageText = @"Queue";
                    CRAlertProbe *probe = [[CRAlertProbe alloc] init];
                    probe->answers = YES;
                    probe->act = ^{
                        after(0.3, ^{
                            inside();
                            press_first_button_of_alert();
                        });
                    };
                    after(0.01, ^{ [probe step]; });
                    [question runModal];
                    stayed = probe->stayed;
                } else {
                    run_modal(window, ^{
                        inside();
                        [NSApp stopModal];
                    });
                }
                over = YES;
            };
            if (fromQueue) dispatch_async(dispatch_get_main_queue(), session);
            else after(0.01, session);
            BOOL ends = pump_until(^BOOL { return over && queued == 1 && late == 1; });
            [window close];
            pump();
            ASSERT_TRUE(ends);
            ASSERT_TRUE(!stayed);
            ASSERT_EQ(queuedInside, fromQueue ? 0 : 1);
            ASSERT_EQ(lateInside, fromQueue ? 0 : 1);
        }
    }
}

/* As in AppKit, in a modal session a key equivalent of the main menu runs only an item which acts on the modal window
   (its target, or whoever answers it, is in that window) or whose target works when modal */
static void test_menu_key_equivalents_in_a_modal_session(void) {
    if (!can_press_keys()) SKIP_TEST("cannot press keys here (GTK 4 without xdotool)");
    NSMenu *saved = NSApp.mainMenu;
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *top = [mainMenu addItemWithTitle:@"File" action:nil keyEquivalent:@""];
    NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
    top.submenu = file;
    NSMenuItem *item = [file addItemWithTitle:@"Act" action:@selector(modalTestAction:) keyEquivalent:@"a"];
    item.keyEquivalentModifierMask = 0;
    CRModalTestTarget *appTarget = [[CRModalTestTarget alloc] init];
    item.target = appTarget;
    NSApp.mainMenu = mainMenu;
    NSWindow *window = show_window(200, 100);
    CRModalTestView *view = (CRModalTestView *)window.contentView;
    /* outside a session the item runs */
    press_key(window);
    int outside = appTarget->actions;
    __block int appInside = -1, worksInside = -1, viewInside = -1, chainInside = -1;
    run_modal(window, ^{
        [window makeFirstResponder:view];
        press_key(window); /* the application's item waits */
        appInside = appTarget->actions;
        appTarget->worksWhenModal = YES;
        press_key(window);
        worksInside = appTarget->actions;
        item.target = view; /* a view of the modal window */
        press_key(window);
        viewInside = view->actions;
        item.target = nil; /* the responder chain: the view, which is in the modal window */
        press_key(window);
        chainInside = view->actions;
        [NSApp stopModal];
    });
    NSApp.mainMenu = saved;
    ASSERT_EQ(outside, 1);
    ASSERT_EQ(appInside, 1);
    ASSERT_EQ(worksInside, 2);
    ASSERT_EQ(viewInside, 1);
    ASSERT_EQ(chainInside, 2);
    [window close];
    pump();
}

/* As measured on macOS: NSApp.keyWindow is the window whose isKeyWindow is YES, NSApp.mainWindow the one whose
   isMainWindow is. While the program is not the active one (here: no window manager gives a window the focus, or Windows
   has taken it away) no window is, and both are nil, also for a window which was shown with makeKeyAndOrderFront:. An
   action without a target still finds the window shown last. */
#if defined(_WIN32) || CR_GTK == 3
static void wait_until_inactive(void) {
    for (int i = 0; i < 100 && NSApp.active; i++) pump_for_a_while();
}
#endif

static BOOL key_window_is(NSWindow *key, NSArray<NSWindow *> *windows) {
    if (NSApp.keyWindow != key || NSApp.mainWindow != key) return NO;
    for (NSWindow *window in windows) {
        if (window.isKeyWindow != (window == key) || window.isMainWindow != (window == key)) return NO;
    }
    return YES;
}

static void test_key_window_of_the_application_says_it_is_the_key_one(void) {
    NSWindow *first = show_window(200, 100), *second = show_window(200, 100);
    NSArray<NSWindow *> *both = @[ first, second ];
    BOOL shown = key_window_is(second.isKeyWindow ? second : nil, both);
    BOOL inactive = YES;
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(second);
    _CRTrackingAppActive = 0;
    SendMessageW(hwnd, WM_ACTIVATE, WA_INACTIVE, 0);
    wait_until_inactive();
    inactive = key_window_is(nil, both) && !NSApp.active;
#endif
    id target = [NSApp targetForAction:@selector(modalTestAction:)];
#ifdef _WIN32
    _CRTrackingAppActive = -1;
    SendMessageW(hwnd, WM_ACTIVATE, WA_ACTIVE, 0);
    shown = shown && key_window_is(second, both);
#endif
    id wanted = second.contentView;
    [second close];
    [first close];
    pump();
    ASSERT_TRUE(shown);
    ASSERT_TRUE(inactive);
    ASSERT_TRUE(target == wanted);
}

/* --- The main window and the active program ---
   The orders of the notifications are those measured on macOS, without the notes AppKit sends in between to the
   observers which came first. */

@interface CRNoMainWindow : NSWindow
@end
@implementation CRNoMainWindow
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface CRMainWindowLog : NSObject <NSWindowDelegate> {
@public
    NSMutableString *log;
}
@end
@implementation CRMainWindowLog
- (instancetype)init {
    if ((self = [super init])) {
        log = [NSMutableString string];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        for (NSString *name in @[ NSApplicationWillBecomeActiveNotification, NSApplicationDidBecomeActiveNotification,
                                  NSApplicationWillResignActiveNotification, NSApplicationDidResignActiveNotification ]) {
            [center addObserver:self selector:@selector(app:) name:name object:NSApp];
        }
        [center addObserver:self selector:@selector(mainNote:) name:NSWindowDidBecomeMainNotification object:nil];
        [center addObserver:self selector:@selector(mainNote:) name:NSWindowDidResignMainNotification object:nil];
    }
    return self;
}
- (void)add:(NSString *)what { [log appendFormat:@"%@%@", log.length ? @", " : @"", what]; }
- (void)app:(NSNotification *)note {
    [self add:[note.name stringByReplacingOccurrencesOfString:@"ActiveNotification" withString:@""]];
}
/* (the observers hear of it right after the delegate) */
- (void)mainNote:(NSNotification *)note {
    (void)note;
    [log appendString:@"!"];
}
- (void)windowDidBecomeKey:(NSNotification *)n { [self add:[[n.object title] stringByAppendingString:@"+key"]]; }
- (void)windowDidResignKey:(NSNotification *)n { [self add:[[n.object title] stringByAppendingString:@"-key"]]; }
- (void)windowDidBecomeMain:(NSNotification *)n { [self add:[[n.object title] stringByAppendingString:@"+main"]]; }
- (void)windowDidResignMain:(NSNotification *)n { [self add:[[n.object title] stringByAppendingString:@"-main"]]; }
- (NSString *)take {
    NSString *taken = [log copy];
    [log setString:@""];
    return [taken stringByReplacingOccurrencesOfString:@"NSApplication" withString:@""];
}
@end

static NSWindow *logged_window(Class class, NSString *title, CRMainWindowLog *log, NSWindowStyleMask style) {
    NSWindow *window = [[class alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                styleMask:style
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    window.releasedWhenClosed = NO;
    window.title = title;
    window.delegate = log;
    return window;
}

static void test_can_become_main_window(void) {
    NSWindow *window = logged_window([NSWindow class], @"A", nil, NSWindowStyleMaskTitled);
    NSWindow *bare = logged_window([NSWindow class], @"B", nil, NSWindowStyleMaskBorderless);
    NSWindow *panel = logged_window([NSPanel class], @"P", nil, NSWindowStyleMaskTitled);
    NSWindow *sheet = logged_window([NSWindow class], @"S", nil, NSWindowStyleMaskTitled);
    ASSERT_TRUE(!window.canBecomeMainWindow);
    for (NSWindow *w in @[ window, bare, panel ]) [w orderFront:nil];
    [window beginSheet:sheet completionHandler:nil];
    pump();
    BOOL can = window.canBecomeMainWindow, bareCan = bare.canBecomeMainWindow, panelCan = panel.canBecomeMainWindow,
         sheetCan = sheet.canBecomeMainWindow;
    [window endSheet:sheet];
    for (NSWindow *w in @[ panel, bare, window ]) [w close];
    pump();
    ASSERT_TRUE(can);
    ASSERT_TRUE(!bareCan && !panelCan && !sheetCan);
    ASSERT_TRUE(!window.canBecomeMainWindow);
}

#if defined(_WIN32) || CR_GTK == 3
/* The window gets the focus from the one which has it (on GTK a synthetic one: no window manager in the container) */
static void give_focus(NSWindow *window) {
#ifdef _WIN32
    [window makeKeyAndOrderFront:nil];
#else
    if (!window.isVisible) [window orderFront:nil];
    for (NSWindow *other in NSApp.windows) {
        if (other != window && other.isKeyWindow) _cr_gtk_test_window_focus_change([other _gtkWindowWidget], FALSE);
    }
    _cr_gtk_test_window_focus_change([window _gtkWindowWidget], TRUE);
#endif
}

/* Another program gets the focus */
static void lose_focus(void) {
    _CRTrackingAppActive = 0;
    for (NSWindow *window in NSApp.windows) {
        if (!window.isKeyWindow) continue;
#ifdef _WIN32
        SendMessageW(_cr_win32_window_hwnd(window), WM_ACTIVATE, WA_INACTIVE, 0);
#else
        _cr_gtk_test_window_focus_change([window _gtkWindowWidget], FALSE);
#endif
    }
    wait_until_inactive();
}

static void regain_focus(NSWindow *window) {
    _CRTrackingAppActive = -1;
#ifdef _WIN32
    SendMessageW(_cr_win32_window_hwnd(window), WM_ACTIVATE, WA_ACTIVE, 0);
#else
    _cr_gtk_test_window_focus_change([window _gtkWindowWidget], TRUE);
#endif
}

#define ASSERT_LOGGED(expected) ASSERT_STR_EQ([[log take] UTF8String], expected)
#define ASSERT_KEY_AND_MAIN(k, m)                                                                             \
    ASSERT_TRUE(NSApp.keyWindow == (k) && NSApp.mainWindow == (m) && (!(m) || [(NSWindow *)(m) isMainWindow]))

static void test_main_window_stays_while_a_panel_or_a_sheet_is_key(void) {
    close_shown_windows();
    lose_focus();
    CRMainWindowLog *log = [CRMainWindowLog new];
    const NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable;
    NSWindow *a = logged_window([NSWindow class], @"A", log, style), *b = logged_window([NSWindow class], @"B", log, style);
    NSWindow *panel = logged_window([NSPanel class], @"P", log, style);
    NSWindow *never = logged_window([CRNoMainWindow class], @"N", log, style);
    NSWindow *sheet = logged_window([NSWindow class], @"S", log, style);
    ASSERT_TRUE(!NSApp.active);
    ASSERT_KEY_AND_MAIN(nil, nil);

    _CRTrackingAppActive = -1;
    give_focus(a);
    ASSERT_LOGGED("WillBecome, A+main!, A+key, DidBecome");
    ASSERT_TRUE(NSApp.active);
    ASSERT_KEY_AND_MAIN(a, a);
    give_focus(panel);
    ASSERT_LOGGED("A-key, P+key");
    ASSERT_KEY_AND_MAIN(panel, a);
    give_focus(b);
    ASSERT_LOGGED("P-key, B+key, A-main!, B+main!");
    ASSERT_KEY_AND_MAIN(b, b);
    give_focus(never);
    ASSERT_LOGGED("B-key, N+key");
    ASSERT_KEY_AND_MAIN(never, b);

    /* the window of a sheet is the main one */
    [a beginSheet:sheet completionHandler:nil];
    give_focus(sheet);
    ASSERT_LOGGED("N-key, B-main!, A+main!, S+key");
    ASSERT_KEY_AND_MAIN(sheet, a);
    [a endSheet:sheet];
    give_focus(a);
    ASSERT_KEY_AND_MAIN(a, a);
    [log take];

    /* by itself, without the keys; not one which cannot be it */
    [b makeMainWindow];
    ASSERT_LOGGED("A-main!, B+main!");
    ASSERT_KEY_AND_MAIN(a, b);
    [never makeMainWindow];
    [panel makeMainWindow];
    ASSERT_LOGGED("");
    give_focus(panel);
    [log take];

    /* a hidden window is not the main one any more, and no other one becomes it */
    [b orderOut:nil];
    ASSERT_LOGGED("B-main!");
    ASSERT_KEY_AND_MAIN(panel, nil);
    for (NSWindow *w in @[ sheet, panel, never, b, a ]) [w close];
    [[NSNotificationCenter defaultCenter] removeObserver:log];
    pump();
}

/* The first window is nearer to the user than the second one, by the system's own order */
static BOOL is_in_front_of(NSWindow *front, NSWindow *back) {
#ifdef _WIN32
    HWND wanted = _cr_win32_window_hwnd(front);
    for (HWND h = GetWindow(_cr_win32_window_hwnd(back), GW_HWNDPREV); h; h = GetWindow(h, GW_HWNDPREV)) {
        if (h == wanted) return YES;
    }
    return NO;
#else
    /* (no window manager: the windows are the children of the root window, the one in front is the last) */
    unsigned long (*xid)(GdkWindow *) = (unsigned long (*)(GdkWindow *))dlsym(RTLD_DEFAULT, "gdk_x11_window_get_xid");
    void *(*display)(GdkDisplay *) = (void *(*)(GdkDisplay *))dlsym(RTLD_DEFAULT, "gdk_x11_display_get_xdisplay");
    int (*tree)(void *, unsigned long, unsigned long *, unsigned long *, unsigned long **, unsigned int *) =
        (int (*)(void *, unsigned long, unsigned long *, unsigned long *, unsigned long **, unsigned int *))dlsym(
            RTLD_DEFAULT, "XQueryTree");
    int (*release)(void *) = (int (*)(void *))dlsym(RTLD_DEFAULT, "XFree");
    if (!xid || !display || !tree || !release) return NO;
    unsigned long a = xid(gtk_widget_get_window([front _gtkWindowWidget]));
    unsigned long b = xid(gtk_widget_get_window([back _gtkWindowWidget]));
    unsigned long root = 0, parent = 0, *children = NULL;
    unsigned int count = 0;
    int placeOfA = -1, placeOfB = -1;
    if (!tree(display(gdk_display_get_default()), xid(gdk_get_default_root_window()), &root, &parent, &children, &count)) {
        return NO;
    }
    for (unsigned int i = 0; i < count; i++) {
        if (children[i] == a) placeOfA = (int)i;
        if (children[i] == b) placeOfB = (int)i;
    }
    if (children) release(children);
    return placeOfA >= 0 && placeOfB >= 0 && placeOfA > placeOfB;
#endif
}

/* As measured on macOS: the end of a sheet doesn't change the order of the windows. A window which was opened over the
   sheet meanwhile, such as one with the errors of the work the sheet shows, isn't covered by the sheet's window, and
   keeps the keys if it has them. */
static void test_end_of_a_sheet_leaves_the_windows_in_their_order(void) {
    close_shown_windows();
    NSWindow *parent = show_window(300, 200), *other = new_window(200, 100), *sheet = new_window(100, 50);
    give_focus(parent);
    [parent beginSheet:sheet completionHandler:nil];
    give_focus(sheet);
    pump();
    /* it takes the keys */
    [other makeKeyAndOrderFront:nil];
    give_focus(other);
    pump();
    BOOL openedInFront = is_in_front_of(other, parent) && other.isKeyWindow;
    [parent endSheet:sheet];
    pump();
    BOOL staysInFront = is_in_front_of(other, parent), keepsKeys = other.isKeyWindow;

    /* it comes to the front without the keys: these go from the sheet to its window */
    give_focus(parent);
    [parent makeKeyAndOrderFront:nil];
    pump();
    BOOL covered = is_in_front_of(parent, other);
    [parent beginSheet:sheet completionHandler:nil];
    give_focus(sheet);
    pump();
    [other orderFront:nil];
    pump();
    BOOL raised = is_in_front_of(other, parent) && !other.isKeyWindow;
    [parent endSheet:sheet];
    pump();
    BOOL staysRaised = is_in_front_of(other, parent);
#ifdef _WIN32
    BOOL keysAreBack = parent.isKeyWindow;
#else
    BOOL keysAreBack = !other.isKeyWindow;
#endif

    /* nothing was opened meanwhile: the window of the sheet is in front, with the keys */
    [parent makeKeyAndOrderFront:nil];
    give_focus(parent);
    [parent beginSheet:sheet completionHandler:nil];
    give_focus(sheet);
    pump();
    [parent endSheet:sheet];
    pump();
    BOOL parentInFront = is_in_front_of(parent, other);
    for (NSWindow *w in @[ sheet, other, parent ]) [w close];
    pump();
    ASSERT_TRUE(openedInFront);
    ASSERT_TRUE(staysInFront);
    ASSERT_TRUE(keepsKeys);
    ASSERT_TRUE(covered);
    ASSERT_TRUE(raised);
    ASSERT_TRUE(staysRaised);
    ASSERT_TRUE(keysAreBack);
    ASSERT_TRUE(parentInFront);
}

/* --- Who gets an action without a target (all measured on macOS) --- */

@interface NSObject (CRChainTest)
- (void)chainTestAction:(id)sender;
@end

static __unsafe_unretained id g_answering, g_performed; /* the only one which answers the action; who got it */

#define CHAIN_MEMBER(name, base)                                                                              \
    @interface name : base                                                                                    \
    @end                                                                                                      \
    @implementation name                                                                                      \
    -(BOOL)respondsToSelector : (SEL)selector {                                                               \
        if (sel_isEqual(selector, @selector(chainTestAction:))) return g_answering == self;                   \
        return [super respondsToSelector:selector];                                                           \
    }                                                                                                         \
    -(BOOL)acceptsFirstResponder { return YES; }                                                              \
    -(void)chainTestAction : (id)sender {                                                                     \
        (void)sender;                                                                                         \
        g_performed = self;                                                                                   \
    }                                                                                                         \
    -(BOOL)validateMenuItem : (NSMenuItem *)item {                                                            \
        item.title = @"asked";                                                                                \
        return NO;                                                                                            \
    }                                                                                                         \
    @end
CHAIN_MEMBER(CRChainView, NSView)
CHAIN_MEMBER(CRChainWindow, NSWindow)
CHAIN_MEMBER(CRChainPanel, NSPanel)
CHAIN_MEMBER(CRChainController, NSWindowController)
CHAIN_MEMBER(CRChainDelegate, NSObject)

/* A window with a first responder in its content view: @[ first responder, content, window, controller, delegate ] */
static NSArray *chain_of(Class class, NSUInteger style) {
    NSWindow *window = [[class alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                styleMask:style
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    window.releasedWhenClosed = NO;
    NSView *content = [[CRChainView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSView *first = [[CRChainView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    [content addSubview:first];
    window.contentView = content;
    CRChainController *controller = [[CRChainController alloc] initWithWindow:window];
    CRChainDelegate *delegate = [[CRChainDelegate alloc] init];
    window.delegate = (id)delegate;
    [window orderFront:nil];
    [window makeFirstResponder:first];
    return @[ first, content, window, controller, delegate ];
}

/* For each of the members a letter: "-" -targetForAction: does not find it, "t" it does, but the action is not sent to
   it and an item is not validated by it, "S" it is; "?" these do not agree. */
static NSString *reached(NSArray *members) {
    NSMutableString *result = [NSMutableString string];
    for (id member in members) {
        g_answering = member;
        g_performed = nil;
        BOOL found = [NSApp targetForAction:@selector(chainTestAction:)] == member;
        BOOL sent = [NSApp sendAction:@selector(chainTestAction:) to:nil from:nil];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(chainTestAction:) keyEquivalent:@""];
        _CRMenuItemValidate(item, nil);
        BOOL asked = [item.title isEqualToString:@"asked"];
        NSToolbarItem *tool = [[NSToolbarItem alloc] initWithItemIdentifier:@"tool"];
        tool.action = @selector(chainTestAction:);
        [tool validate];
        BOOL agree = sent == (g_performed == member) && sent == asked && sent == tool.enabled && (found || !sent);
        [result appendString:!agree ? @"?" : sent ? @"S" : found ? @"t" : @"-"];
    }
    g_answering = nil;
    return result;
}

#define ASSERT_REACHED(members, expected) ASSERT_STR_EQ([reached(members) UTF8String], expected)

static void test_actions_reach_the_main_window_behind_a_panel(void) {
    close_shown_windows();
    lose_focus();
    _CRTrackingAppActive = -1;
    const NSUInteger style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable;
    id savedDelegate = NSApp.delegate;
    CRChainDelegate *appDelegate = [[CRChainDelegate alloc] init];
    NSApp.delegate = (id)appDelegate;
    NSArray *app = @[ appDelegate ];
    NSArray *mainOnes = chain_of([CRChainWindow class], style), *panelOnes = chain_of([CRChainPanel class], style);
    NSArray *sheetOnes = chain_of([CRChainPanel class], NSWindowStyleMaskTitled);
    NSWindow *main = mainOnes[2], *panel = panelOnes[2], *sheet = sheetOnes[2];
    [sheet orderOut:nil];
    give_focus(main);
    ASSERT_KEY_AND_MAIN(main, main);
    ASSERT_REACHED(mainOnes, "SSSSS");
    ASSERT_REACHED(panelOnes, "-----");
    ASSERT_REACHED(app, "S");
    give_focus(panel);
    ASSERT_KEY_AND_MAIN(panel, main);
    ASSERT_REACHED(panelOnes, "SSSSS");
    ASSERT_REACHED(mainOnes, "SSSSS");
    ASSERT_REACHED(app, "S");

    /* a view of the main window which is not in the chain of its first responder */
    NSView *other = [[CRChainView alloc] initWithFrame:NSMakeRect(60, 0, 50, 50)];
    [main.contentView addSubview:other];
    ASSERT_REACHED(@[ other ], "-");

    /* a modal session for the panel: neither the main window nor the program */
    __block NSString *panelInside = nil, *mainInside = nil, *appInside = nil;
    run_modal(panel, ^{
        give_focus(panel);
        panelInside = reached(panelOnes);
        mainInside = reached(mainOnes);
        appInside = reached(app);
        [NSApp stopModal];
    });
    ASSERT_STR_EQ([panelInside UTF8String], "SSSSS");
    ASSERT_STR_EQ([mainInside UTF8String], "ttttt");
    ASSERT_STR_EQ([appInside UTF8String], "t");
    /* for the main window: the program is reached */
    run_modal(main, ^{
        give_focus(main);
        mainInside = reached(mainOnes);
        appInside = reached(app);
        [NSApp stopModal];
    });
    ASSERT_STR_EQ([mainInside UTF8String], "SSSSS");
    ASSERT_STR_EQ([appInside UTF8String], "S");

    /* a sheet: the main window itself, not what is in it and its delegate */
    [main beginSheet:sheet completionHandler:nil];
    give_focus(sheet);
    ASSERT_KEY_AND_MAIN(sheet, main);
    ASSERT_REACHED(sheetOnes, "SSSSS");
    ASSERT_REACHED(mainOnes, "ttStt");
    ASSERT_REACHED(app, "S");
    [main endSheet:sheet];
    for (NSWindow *window in @[ sheet, panel, main ]) [window close];
    NSApp.delegate = savedDelegate;
    pump();
}

/* Another program gets the focus, and the user comes back: to the panel, and to the main window there was. The focus
   going from one window to another one is not that, also with a gap between. */
static void test_application_is_active_while_a_window_has_the_focus(void) {
    close_shown_windows();
    lose_focus();
    CRMainWindowLog *log = [CRMainWindowLog new];
    const NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable;
    NSWindow *a = logged_window([NSWindow class], @"A", log, style), *b = logged_window([NSWindow class], @"B", log, style);
    NSWindow *panel = logged_window([NSPanel class], @"P", log, style);
    _CRTrackingAppActive = -1;
    give_focus(b);
    give_focus(a);
    give_focus(panel);
    for (int i = 0; i < 4; i++) pump_for_a_while();
    ASSERT_LOGGED("WillBecome, B+main!, B+key, DidBecome, B-key, A+key, B-main!, A+main!, A-key, P+key");
    ASSERT_TRUE(NSApp.active);

    lose_focus();
    ASSERT_LOGGED("P-key, WillResign, A-main!, DidResign");
    ASSERT_TRUE(!NSApp.active);
    ASSERT_KEY_AND_MAIN(nil, nil);
    regain_focus(panel);
    ASSERT_LOGGED("WillBecome, A+main!, P+key, DidBecome");
    ASSERT_TRUE(NSApp.active);
    ASSERT_KEY_AND_MAIN(panel, a);

    /* a dialog of the system has the focus: the program is still active, until that goes too */
    _CRTrackingAppActive = 1;
#ifdef _WIN32
    SendMessageW(_cr_win32_window_hwnd(panel), WM_ACTIVATE, WA_INACTIVE, 0);
#else
    _cr_gtk_test_window_focus_change([panel _gtkWindowWidget], FALSE);
#endif
    for (int i = 0; i < 4; i++) pump_for_a_while();
    ASSERT_LOGGED("P-key");
    ASSERT_TRUE(NSApp.active);
    ASSERT_KEY_AND_MAIN(nil, a);
    lose_focus();
    ASSERT_LOGGED("WillResign, A-main!, DidResign");
    _CRTrackingAppActive = -1;
    for (NSWindow *w in @[ panel, b, a ]) [w close];
    [[NSNotificationCenter defaultCenter] removeObserver:log];
    pump();
}
#endif

#if defined(_WIN32) || CR_GTK == 3
/* The key window is closed and released, and no other window of the program gets the focus */
static void test_application_is_inactive_when_its_key_window_is_gone(void) {
    close_shown_windows();
    lose_focus();
    __weak NSWindow *gone = nil;
    @autoreleasepool {
        NSWindow *window = new_window(200, 100);
        window.releasedWhenClosed = NO;
        gone = window;
        _CRTrackingAppActive = -1;
        give_focus(window);
        ASSERT_TRUE(NSApp.active);
        _CRTrackingAppActive = 0;
        [window close];
    }
    wait_until_inactive();
    _CRTrackingAppActive = -1;
    ASSERT_TRUE(gone == nil);
    ASSERT_TRUE(!NSApp.active);
}
#endif

#if !defined(_WIN32) && CR_GTK == 3
/* The window of an open menu may have the focus: the program is still active. The list of a pop-up button is kept when it
   closes, and on Wayland GTK does not hear that it loses the focus: it is active for GTK from then on, but does not keep
   the program active. */
static void test_application_is_active_while_a_menu_is_open(void) {
    close_shown_windows();
    lose_focus();
    CRMainWindowLog *log = [CRMainWindowLog new];
    NSWindow *a = logged_window([NSWindow class], @"A", log, NSWindowStyleMaskTitled | NSWindowStyleMaskClosable);
    _CRTrackingAppActive = -1;
    give_focus(a);
    [log take];
    GtkWidget *menu = gtk_window_new(GTK_WINDOW_POPUP);
    gtk_widget_show(menu);
    gtk_grab_add(menu);
    _cr_gtk_test_window_focus_change([a _gtkWindowWidget], FALSE);
    _cr_gtk_test_window_focus_change(menu, TRUE);
    for (int i = 0; i < 10; i++) pump();
    ASSERT_LOGGED("A-key");
    ASSERT_TRUE(NSApp.active);
    ASSERT_KEY_AND_MAIN(nil, a);

    gtk_grab_remove(menu);
    gtk_widget_hide(menu);
    ASSERT_TRUE(gtk_window_is_active(GTK_WINDOW(menu))); /* (what GTK says) */
    wait_until_inactive();
    ASSERT_LOGGED("WillResign, A-main!, DidResign");
    ASSERT_TRUE(!NSApp.active);
    gtk_widget_destroy(menu);
    [a close];
    [[NSNotificationCenter defaultCenter] removeObserver:log];
    pump();
}
#endif

/* --- The delegate has a say in the size the user gives a window --- */

@interface CRSizeDelegate : NSObject <NSWindowDelegate> {
@public
    NSSize asked, answer; /* (no answer: the size it is asked about) */
    int count;
}
@end
@implementation CRSizeDelegate
- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)frameSize {
    (void)sender;
    asked = frameSize;
    count++;
    return answer.width > 0 ? answer : frameSize;
}
@end

static void test_window_delegate_chooses_the_size_the_user_gives(void) {
    close_shown_windows();
    NSWindow *window = show_resizable_window(480, 270);
    CRSizeDelegate *delegate = [CRSizeDelegate new];
    window.delegate = delegate;
    /* as on macOS a size the program sets is not asked about */
    [window setFrame:NSMakeRect(100, 100, 500, 300) display:YES];
    pump();
    [window setContentSize:NSMakeSize(510, 310)];
    pump();
    ASSERT_EQ(delegate->count, 0);
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(window);
    RECT outer, at;
    GetWindowRect(hwnd, &outer);
    NSSize before = window.frame.size;
    /* the size it is asked about is that of the frame */
    at = outer;
    at.right += 40;
    at.bottom += 30;
    SendMessageW(hwnd, WM_SIZING, WMSZ_BOTTOMRIGHT, (LPARAM)&at);
    ASSERT_EQ(delegate->count, 1);
    ASSERT_DOUBLE_EQ(delegate->asked.width, before.width + 40, 1.0);
    ASSERT_DOUBLE_EQ(delegate->asked.height, before.height + 30, 1.0);
    ASSERT_TRUE(at.right == outer.right + 40 && at.bottom == outer.bottom + 30);
    /* the dragged side moves to the size of the answer, the other one stays */
    delegate->answer = NSMakeSize(before.width + 10, before.height + 20);
    SendMessageW(hwnd, WM_SIZING, WMSZ_BOTTOMRIGHT, (LPARAM)&at);
    ASSERT_TRUE(at.left == outer.left && at.top == outer.top);
    ASSERT_TRUE(at.right == outer.right + 10 && at.bottom == outer.bottom + 20);
    at = outer;
    at.left -= 40;
    at.top -= 30;
    SendMessageW(hwnd, WM_SIZING, WMSZ_TOPLEFT, (LPARAM)&at);
    ASSERT_TRUE(at.right == outer.right && at.bottom == outer.bottom);
    ASSERT_TRUE(at.left == outer.left - 10 && at.top == outer.top - 20);
#else
    user_resizes(window, 640, 400);
    ASSERT_TRUE(delegate->count >= 1);
    ASSERT_DOUBLE_EQ(delegate->asked.width, 640, 1.0);
    ASSERT_DOUBLE_EQ(delegate->asked.height, 400, 1.0);
    ASSERT_WINDOW_SIZE(window, 640.0, 400.0);
    delegate->answer = NSMakeSize(600, 300);
    user_resizes(window, 700, 420);
    pump();
    ASSERT_DOUBLE_EQ(delegate->asked.width, 700, 1.0);
    ASSERT_WINDOW_SIZE(window, 600.0, 300.0);
    /* a size below the least one: it is not asked for again and again */
    delegate->answer = NSMakeSize(50, 40);
    int count = delegate->count;
    user_resizes(window, 660, 410);
    for (int i = 0; i < 4; i++) pump_for_a_while();
    /* (GTK 4 gives the window two sizes on the way, the user's and the least one, and each can be asked about four times) */
    ASSERT_TRUE(delegate->count > count && delegate->count <= count + 8);
    ASSERT_TRUE(window.frame.size.width >= 200.0 && window.frame.size.height >= 100.0);
    count = delegate->count;
    for (int i = 0; i < 4; i++) pump_for_a_while();
    ASSERT_EQ(delegate->count, count);
#endif
    [window close];
    pump();
}

/* --- The largest size (all measured on macOS) --- */

static void test_least_and_largest_size_of_frame_and_content_are_one_limit(void) {
    close_shown_windows();
    NSWindow *window = show_resizable_window(300, 200);
    window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"LimitTest"];
    pump();
    CGFloat chrome = window.frame.size.height - window.contentView.frame.size.height;
    ASSERT_TRUE(window.maxSize.width > 1e30 && window.maxSize.height > 1e30 && window.contentMaxSize.height > 1e30);
    window.maxSize = NSMakeSize(500, 400);
    ASSERT_DOUBLE_EQ(window.contentMaxSize.width, 500, 0.01);
    ASSERT_DOUBLE_EQ(window.contentMaxSize.height, 400 - chrome, 0.01);
    window.contentMaxSize = NSMakeSize(450, 300);
    ASSERT_DOUBLE_EQ(window.maxSize.width, 450, 0.01);
    ASSERT_DOUBLE_EQ(window.maxSize.height, 300 + chrome, 0.01);
    window.contentMinSize = NSMakeSize(120, 80);
    ASSERT_DOUBLE_EQ(window.minSize.height, 80 + chrome, 0.01);
    window.minSize = NSMakeSize(130, 90);
    ASSERT_DOUBLE_EQ(window.contentMinSize.width, 130, 0.01);
    ASSERT_DOUBLE_EQ(window.contentMinSize.height, 90 - chrome, 0.01);
    [window close];
    pump();
}

static void test_largest_size_does_not_limit_the_program(void) {
    close_shown_windows();
    NSWindow *window = show_resizable_window(300, 200);
    window.maxSize = NSMakeSize(250, 180);
    pump();
    ASSERT_WINDOW_SIZE(window, 300.0, 200.0);
    [window setFrame:NSMakeRect(100, 100, 400, 350) display:YES];
    pump();
    ASSERT_WINDOW_SIZE(window, 400.0, 350.0);
    [window setContentSize:NSMakeSize(350, 300)];
    pump();
    ASSERT_WINDOW_SIZE(window, 350.0, 300.0);
    [window orderOut:nil];
    pump();
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_WINDOW_SIZE(window, 350.0, 300.0);
    [window close];
    pump();
}

#if defined(_WIN32) || CR_GTK == 3
static void test_largest_size_limits_the_user(void) {
    close_shown_windows();
    NSWindow *window = show_resizable_window(300, 200);
    window.maxSize = NSMakeSize(450, 350);
    user_resizes(window, 700, 600);
    ASSERT_WINDOW_SIZE(window, 450.0, 350.0);
    user_resizes(window, 400, 300);
    ASSERT_WINDOW_SIZE(window, 400.0, 300.0);
    /* one direction only */
    window.maxSize = NSMakeSize(1000, 300);
    user_resizes(window, 600, 500);
    ASSERT_WINDOW_SIZE(window, 600.0, 300.0);
    /* the least size wins */
    window.minSize = NSMakeSize(380, 280);
    window.maxSize = NSMakeSize(300, 200);
    user_resizes(window, 390, 290);
    pump();
    user_resizes(window, 700, 600);
    ASSERT_WINDOW_SIZE(window, 390.0, 290.0); /* (what it had: not larger again) */
    /* no limit any more */
    window.maxSize = NSMakeSize(FLT_MAX, FLT_MAX);
    user_resizes(window, 640, 480);
    ASSERT_WINDOW_SIZE(window, 640.0, 480.0);
    [window close];
    pump();
}

@interface CRLimitToolbarDelegate : NSObject <NSToolbarDelegate>
@end
@implementation CRLimitToolbarDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"button" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.view = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
    return item;
}
@end

/* a dialog of a fixed height: the toolbar is not taken from its content */
static void test_sizes_of_the_content_limit_the_user(void) {
    close_shown_windows();
    NSWindow *window = show_resizable_window(300, 120);
    CRLimitToolbarDelegate *delegate = [CRLimitToolbarDelegate new];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"ContentLimitTest"];
    toolbar.delegate = delegate;
    window.toolbar = toolbar;
    pump();
    window.contentMinSize = NSMakeSize(250, 120);
    window.contentMaxSize = NSMakeSize(500, 120);
    pump();
    ASSERT_TRUE(window.frame.size.height - window.contentView.frame.size.height > 1.0);
    user_resizes(window, 700, 600);
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.width, 500.0, 1.0);
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.height, 120.0, 1.0);
    user_resizes(window, 50, 20);
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.width, 250.0, 1.0);
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.height, 120.0, 1.0);
    window.toolbar = nil;
    [window close];
    pump();
}
#endif

static void test_content_which_needs_more_wins_over_the_largest_size(void) {
    close_shown_windows();
    NSWindow *window = show_resizable_window(300, 200);
    window.maxSize = NSMakeSize(320, 260);
    NSView *content = window.contentView, *view = [[NSView alloc] initWithFrame:NSZeroRect];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:view];
    NSLayoutConstraint *width = [view.widthAnchor constraintGreaterThanOrEqualToConstant:500];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:content.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        width,
        [view.heightAnchor constraintGreaterThanOrEqualToConstant:400],
    ]];
    pump();
    [window setFrame:NSMakeRect(100, 100, 300, 250) display:YES];
    pump();
    ASSERT_WINDOW_SIZE(window, 500.0, 400.0);
    /* it needs still more while the window is shown */
    width.constant = 560;
    pump();
    [window setFrame:NSMakeRect(100, 100, 300, 250) display:YES];
    pump();
    ASSERT_WINDOW_SIZE(window, 560.0, 400.0);
    [window close];
    pump();
}

static void test_zoom_and_saved_frame_keep_to_the_largest_size(void) {
    close_shown_windows();
    NSWindow *window = show_resizable_window(300, 200);
    CRSizeDelegate *delegate = [CRSizeDelegate new];
    window.minSize = NSMakeSize(200, 150);
    window.maxSize = NSMakeSize(450, 350);
    window.delegate = delegate;
    [window zoom:nil];
    pump();
    ASSERT_WINDOW_SIZE(window, 450.0, 350.0);
    ASSERT_TRUE(delegate->count >= 1);
    [window zoom:nil];
    pump();
    ASSERT_WINDOW_SIZE(window, 300.0, 200.0);
    window.delegate = nil;

    NSString *key = @"NSWindow Frame ApeKittenTestLimits";
    CGFloat screenHeight = NSScreen.mainScreen.frame.size.height;
    [[NSUserDefaults standardUserDefaults] setObject:@[ @120, @(screenHeight - 100.0), @700, @600 ] forKey:key];
    [window setFrameUsingName:@"ApeKittenTestLimits"];
    pump();
    ASSERT_WINDOW_SIZE(window, 450.0, 350.0);
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
    [window close];
    pump();
}

void run_app_modal_tests(void) {
    printf("=== Window list, screen coordinates, modal sessions ===\n");
    @autoreleasepool {
        [NSApplication sharedApplication];
    }
    RUN_TEST(test_key_window_of_the_application_says_it_is_the_key_one);
    RUN_TEST(test_can_become_main_window);
#if defined(_WIN32) || CR_GTK == 3
    RUN_TEST(test_main_window_stays_while_a_panel_or_a_sheet_is_key);
    RUN_TEST(test_end_of_a_sheet_leaves_the_windows_in_their_order);
    RUN_TEST(test_actions_reach_the_main_window_behind_a_panel);
    RUN_TEST(test_application_is_active_while_a_window_has_the_focus);
    RUN_TEST(test_application_is_inactive_when_its_key_window_is_gone);
#endif
#if !defined(_WIN32) && CR_GTK == 3
    RUN_TEST(test_application_is_active_while_a_menu_is_open);
#endif
    RUN_TEST(test_window_delegate_chooses_the_size_the_user_gives);
    RUN_TEST(test_least_and_largest_size_of_frame_and_content_are_one_limit);
    RUN_TEST(test_largest_size_does_not_limit_the_program);
#if defined(_WIN32) || CR_GTK == 3
    RUN_TEST(test_largest_size_limits_the_user);
    RUN_TEST(test_sizes_of_the_content_limit_the_user);
#endif
    RUN_TEST(test_content_which_needs_more_wins_over_the_largest_size);
    RUN_TEST(test_zoom_and_saved_frame_keep_to_the_largest_size);
    RUN_TEST(test_windows_are_listed_in_creation_order);
    RUN_TEST(test_windows_forget_released_windows);
    RUN_TEST(test_shown_window_is_kept_until_closed);
    RUN_TEST(test_released_when_closed_defaults);
    RUN_TEST(test_hides_on_deactivate_defaults);
    RUN_TEST(test_screen_coordinates);
    RUN_TEST(test_frame_origin_is_on_the_screen);
    RUN_TEST(test_set_frame_origin_and_top_left_move_the_window);
    RUN_TEST(test_set_frame_moves_and_sizes_a_placed_window);
    RUN_TEST(test_window_opens_at_its_origin);
    RUN_TEST(test_window_opens_inside_the_screen);
    RUN_TEST(test_window_larger_than_the_screen_is_made_smaller);
    RUN_TEST(test_window_controllers_cascade_their_windows);
    RUN_TEST(test_cascade_top_left_from_point);
    RUN_TEST(test_set_frame_before_the_first_show_of_a_centred_window);
    RUN_TEST(test_screens_list_the_monitors_with_their_work_areas);
    RUN_TEST(test_center_before_showing);
    RUN_TEST(test_window_first_shown_over_the_main_window);
    RUN_TEST(test_window_with_a_chosen_place_is_not_moved);
    RUN_TEST(test_sheet_is_a_dialog_over_its_parent);
    RUN_TEST(test_window_frame_autosave);
    RUN_TEST(test_saved_frame_smaller_than_the_content);
    RUN_TEST(test_saved_frame_beyond_the_screen_opens_inside);
    RUN_TEST(test_saved_frame_which_fits_is_not_moved);
    RUN_TEST(test_saved_frame_taken_while_shown);
    RUN_TEST(test_window_keeps_the_users_size);
#ifndef _WIN32
    RUN_TEST(test_title_bar_of_the_toolkit_is_not_part_of_the_size);
#endif
    RUN_TEST(test_window_with_a_toolbar_keeps_the_users_size);
    RUN_TEST(test_run_modal_returns_the_code);
    RUN_TEST(test_stop_without_a_session_is_ignored);
    RUN_TEST(test_modal_session_blocks_the_other_windows);
    RUN_TEST(test_stop_from_the_main_queue);
    RUN_TEST(test_modal_sessions_nest);
    RUN_TEST(test_default_mode_timers_wait_for_the_end_of_a_session);
    RUN_TEST(test_timer_fire);
    RUN_TEST(test_timer_retains_its_target_while_valid);
    RUN_TEST(test_timer_fire_date_and_interval);
    RUN_TEST(test_modal_mode_timers_wait_for_a_session);
    RUN_TEST(test_tracking_mode_timers_wait_for_the_mouse);
    RUN_TEST(test_default_mode_timers_wait_while_the_mouse_is_tracked);
    RUN_TEST(test_default_mode_timers_wait_while_a_cell_is_pressed);
    RUN_TEST(test_default_mode_timers_wait_while_a_context_menu_is_open);
    RUN_TEST(test_timers_of_an_invented_mode_do_not_fire);
    RUN_TEST(test_live_scroll_ends_in_a_modal_session);
    RUN_TEST(test_main_queue_in_modal_sessions);
    RUN_TEST(test_menu_key_equivalents_in_a_modal_session);
#ifndef _WIN32
    RUN_TEST(test_program_without_a_display_is_told);
#endif
    RUN_TEST(test_escape_in_an_alert);
    RUN_TEST(test_window_shown_during_an_alert_leaves_it_the_keys);
    RUN_TEST(test_window_which_is_not_closable);
    RUN_TEST(test_closing_an_alert_is_escape);
    RUN_TEST(test_alert_buttons_and_their_escape);
#ifndef _WIN32
    RUN_TEST(test_places_of_the_buttons_of_an_alert);
#endif
}
