/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#import <glib-unix.h>
#import <signal.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

extern void _CRDebugInstall(void);

NSApplication *NSApp = nil;

int _cr_css_error_count = 0; /* see _cr_gtk_css_load in _cr_gtk.h */

/* AppKit's regular-size controls are smaller than the GTK theme's: a push button, popup, combo box or text
   field is about 21 px tall and the system font is 13 px, where the GTK theme has 34 px controls. Windows laid
   out with Auto Layout for AppKit's metrics do not fit otherwise. Set APEKITTEN_NO_STYLE=1 to run without this. */
static void _cr_install_default_style(void) {
    if (getenv("APEKITTEN_NO_STYLE")) return;
    if (!gdk_display_get_default()) return;
    /* The default size of every button, entry and spin button. The rules must not reach the window controls of the
       title bar (a CSS node "button" too: class "titlebutton" on GTK 3, "minimize", "maximize" and "close" on GTK
       4): their round shape and size are the theme's. The ":not()" adds to the specificity of the rule, so the rules
       with a class of their own below (which are meant to override these) would lose; this sheet therefore has a
       lower priority than the one below, and every rule there wins over it as before. */
    static const char *baseCss =
#if CR_GTK == 3
        "button:not(.titlebutton), entry, spinbutton { min-height: 21px; padding-top: 0; padding-bottom: 0; }\n"
        "button:not(.titlebutton) { padding-left: 8px; padding-right: 8px; }\n";
#else
        "button:not(.minimize):not(.maximize):not(.close), entry, spinbutton"
        " { min-height: 21px; padding-top: 0; padding-bottom: 0; }\n"
        "button:not(.minimize):not(.maximize):not(.close) { padding-left: 8px; padding-right: 8px; }\n";
#endif
    GtkCssProvider *baseProvider = gtk_css_provider_new();
    _cr_gtk_css_load(baseProvider, baseCss);
    _cr_gtk_css_install_screen(baseProvider, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION - 1);
    g_object_unref(baseProvider);
    static const char *css =
        "window { font-size: 13px; }\n"
        "button.cr-borderless { padding-left: 3px; padding-right: 3px; min-width: 22px; }\n"
        /* a borderless button that is only a picture is as large as the picture, so the gaps around it are
           the ones of the layout */
        "button.cr-borderless.cr-image-only { padding-left: 0; padding-right: 0; min-width: 0; border-left-width: 0;"
        " border-right-width: 0; }\n"
        "entry.search { border-radius: 9999px; }\n"
        "button.cr-alert-button { min-height: 28px; border-radius: 9999px; }\n"
        ".cr-table-header { background-color: @theme_base_color; padding: 3px 6px; }\n"
        /* the line between two header cells: drawn inside the right edge of the title (no layout change), in the
           colour of NSColor.separatorColor (the text colour 16% over the background) */
        ".cr-table-header label.cr-th-sep { box-shadow: inset -1px 0 0 0 alpha(currentColor, 0.16); }\n"
        "list.cr-striped { background-color: @theme_base_color; }\n"
        "list.cr-striped > row:nth-child(odd) { background-color: @theme_base_color; }\n"
        "list.cr-striped > row:nth-child(even) { background-color: alpha(currentColor, 0.04); }\n"
        "list > row:selected { color: @theme_selected_fg_color; }\n"
        "list.cr-striped > row:selected { background-color: @theme_selected_bg_color; color: @theme_selected_fg_color; }\n"
        /* the drop feedback of a table (NSTableView drag and drop): on a row, a line above a row or under the last
           one, the whole table */
        "list > row.cr-drop-on { box-shadow: inset 0 0 0 2px @theme_selected_bg_color;"
        " background-color: alpha(@theme_selected_bg_color, 0.25); }\n"
        "list > row.cr-drop-above { box-shadow: inset 0 2px 0 0 @theme_selected_bg_color; }\n"
        "list > row.cr-drop-below { box-shadow: inset 0 -2px 0 0 @theme_selected_bg_color; }\n"
        "list.cr-drop-table { box-shadow: inset 0 0 0 2px @theme_selected_bg_color; }\n"
        "checkbutton, radiobutton { min-height: 18px; padding-top: 0; padding-bottom: 0; }\n"
        "checkbutton > check, radiobutton > radio { min-height: 14px; min-width: 14px; }\n"
        ".cr-toolbar-item { font-size: 10px; min-height: 0; }\n"
        "notebook > stack { padding-top: 4px; padding-bottom: 4px; }\n"
        "entry.cr-plain-field { border: none; box-shadow: none; outline: none; background: none; padding: 0; min-height: 0; }\n"
        "list > row:selected entry.cr-plain-field:not(.cr-cell-editing),"
        " list > row:selected entry.cr-plain-field:not(.cr-cell-editing) > text { color: @theme_selected_fg_color; }\n"
        "entry.cr-plain-field.cr-cell-editing { background-color: @theme_base_color; color: @theme_text_color;"
        " caret-color: @theme_text_color; border: 1px solid @theme_selected_bg_color; border-radius: 2px; padding: 0 3px; }\n"
        "entry.cr-plain-field.cr-cell-editing > text { color: @theme_text_color; }\n"
        ".cr-toolbar-item.cr-with-icon { background: none; border-color: transparent; box-shadow: none; padding: 4px 10px; border-radius: 6px; }\n"
        "box.cr-segmented > button { padding-left: 2px; padding-right: 2px; }\n"
        "button.cr-circular { padding: 0; min-width: 0; min-height: 0; border-radius: 9999px; border: none; box-shadow: none;"
        " background-image: none; background-color: alpha(currentColor, 0.12); }\n"
        "button.cr-circular:hover { background-color: alpha(currentColor, 0.2); }\n"
        /* the tab strip's colour is 5% towards white in a dark theme (10% towards black in a light one) */
        "window.cr-dark button.cr-circular { background-color: alpha(currentColor, 0.07); }\n"
        "window.cr-dark button.cr-circular:hover { background-color: alpha(currentColor, 0.2); }\n"
        "list.cr-outline > row { padding: 0; min-height: 0; }\n"
        "list.cr-source-list > row { margin: 0 8px; border-radius: 6px; }\n"
        "list.cr-source-list > row:selected { background-color: @theme_selected_bg_color; color: @theme_selected_fg_color; }\n"
        "list.cr-source-list > row:selected label { font-weight: bold; color: @theme_selected_fg_color; }\n"
        "list.cr-source-list > row:selected button.cr-outline-arrow { color: @theme_selected_fg_color; }\n"
        "button.cr-outline-arrow { padding: 0; min-width: 14px; min-height: 14px; margin: 0 2px; }\n"
        /* a disclosure triangle has no button look in any state (the theme's hover/active box is not drawn) */
        "button.cr-outline-arrow, button.cr-outline-arrow:hover, button.cr-outline-arrow:active,"
        " button.cr-outline-arrow:focus, button.cr-outline-arrow:checked, button.cr-outline-arrow:backdrop {"
        " background-image: none; background-color: transparent; border-color: transparent; border-image: none;"
        " box-shadow: none; text-shadow: none; outline-color: transparent; }\n"
        ".cr-outline-group label, label.cr-outline-group { font-weight: bold; font-size: 0.85em; opacity: 0.55; }\n"
        ".cr-toolbar-item.cr-selected { background: alpha(currentColor, 0.18); }\n"
        ".cr-toolbar-item.cr-selected.cr-with-icon label { color: @theme_selected_bg_color; }\n"
        ".cr-about-title { font-size: 16px; font-weight: bold; }\n"
        ".cr-about-version { font-size: 11px; opacity: 0.85; }\n"
        ".cr-about-copyright { font-size: 11px; opacity: 0.85; }\n"
        "textview.cr-about-credits, textview.cr-about-credits > text { background-color: @theme_base_color; color: @theme_text_color; font-size: 12px; }\n";
    GtkCssProvider *provider = gtk_css_provider_new();
    _cr_gtk_css_load(provider, css);
    _cr_gtk_css_install_screen(provider, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(provider);
}

static BOOL g_gtkInitialized = NO;
static int g_openWindowCount = 0;
static GMainLoop *g_mainLoop = NULL;
static BOOL g_inRun = NO;             /* inside -[NSApplication run], including the launch callbacks */
static BOOL g_terminateAsked = NO;    /* the delegate was asked and did not say "cancel" */
static BOOL g_terminateDone = NO;     /* the delegate was told that the application will terminate */

extern void _CRDispatchBridgeInstall(void);

void _CRAppWindowOpened(void) {
    g_openWindowCount++;
}

/* Returns NO if closing the last window triggered termination and the delegate cancelled it
   (e.g. background-jobs alert -> No), so the caller keeps the window open instead of leaving
   a headless process with no menu bar or dock to bring it back. */
BOOL _CRAppWindowClosed(void) {
    if (g_openWindowCount > 0) {
        g_openWindowCount--;
    }
    /* As on macOS, only a running application quits by itself: a program which uses windows without -run
       (a tool, a test) goes on after closing them. */
    if (g_openWindowCount == 0 && g_inRun && !g_terminateAsked && !g_terminateDone) {
        id<NSApplicationDelegate> del = NSApp.delegate;
        /* On Linux there is no global menu bar or Dock reopen, so closing the last window
           terminates the app unless the delegate explicitly opts out. */
        BOOL shouldTerminate = YES;
        if (del && [del respondsToSelector:@selector(applicationShouldTerminateAfterLastWindowClosed:)]) {
            shouldTerminate = [del applicationShouldTerminateAfterLastWindowClosed:NSApp];
        }
        if (shouldTerminate) {
            [NSApp terminate:nil];
            if (!g_terminateAsked && !g_terminateDone) {
                g_openWindowCount++;
                return NO;
            }
        }
    }
    return YES;
}

/* Nested loops which wait for the user (a context menu): termination quits them too. -terminate: is called from
   inside such a loop (the signal handler, a message from the core), the loop of -run stops, but the program
   cannot leave the nested one before the user closes the menu, so it kept running after SIGTERM. */
static GPtrArray *g_nestedLoops = NULL;

void _CRNestedLoopRegister(GMainLoop *loop) {
    if (!g_nestedLoops) g_nestedLoops = g_ptr_array_new();
    g_ptr_array_add(g_nestedLoops, loop);
}

void _CRNestedLoopUnregister(GMainLoop *loop) {
    if (g_nestedLoops) g_ptr_array_remove(g_nestedLoops, loop);
}

static void _cr_quit_nested_loops(void) {
    if (!g_nestedLoops) return;
    for (guint i = 0; i < g_nestedLoops->len; i++) {
        GMainLoop *loop = g_ptr_array_index(g_nestedLoops, i);
        if (g_main_loop_is_running(loop)) g_main_loop_quit(loop);
    }
}

static gboolean _cr_unix_signal_terminate_cb(gpointer user_data);

/* SIGTERM and SIGINT end the application while a loop runs which handles them: the loop of -run, or a nested one
   (an alert of a program that never calls -run, which has no other loop, was killed by the signal). The sources
   stay as long as someone uses them. */
static guint g_termSigSource = 0;
static guint g_intSigSource = 0;
static int g_signalUsers = 0;

static void _cr_signals_retain(void) {
    if (g_signalUsers++ > 0) return;
    g_termSigSource = g_unix_signal_add(SIGTERM, _cr_unix_signal_terminate_cb, (gpointer)(intptr_t)SIGTERM);
    g_intSigSource = g_unix_signal_add(SIGINT, _cr_unix_signal_terminate_cb, (gpointer)(intptr_t)SIGINT);
}

static void _cr_signals_release(void) {
    if (g_signalUsers == 0 || --g_signalUsers > 0) return;
    g_source_remove(g_termSigSource);
    g_source_remove(g_intSigSource);
    g_termSigSource = g_intSigSource = 0;
}

void _CRNestedLoopRun(GMainLoop *loop) {
    _cr_signals_retain();
    _CRNestedLoopRegister(loop);
    g_main_loop_run(loop);
    _CRNestedLoopUnregister(loop);
    _cr_signals_release();
}

BOOL _CRApplicationIsTerminating(void) {
    return g_terminateDone;
}

static gboolean _cr_unix_signal_terminate_cb(gpointer user_data) {
    int sig = (int)(intptr_t)user_data;
    if (g_terminateAsked || g_terminateDone) {
        /* Second signal while already terminating (or waiting in a modal alert): let the default handler exit */
        signal(sig, SIG_DFL);
        raise(sig);
        return G_SOURCE_REMOVE;
    }
    if (NSApp) {
        [NSApp terminate:nil];
    } else if (g_mainLoop && g_main_loop_is_running(g_mainLoop)) {
        g_main_loop_quit(g_mainLoop);
    }
    return G_SOURCE_CONTINUE;
}

@implementation NSApplication

+ (NSApplication *)sharedApplication {
    if (!NSApp) {
        if (!g_gtkInitialized) {
            /* GTK 3 programs hand argv to gtk_init, which makes the program name from it; GTK 4 has no arguments,
               and without a program name the window has no application id: the dock shows "GTK Application" and
               cannot find the .desktop file (and with it the icon). The executable's name is the id that the
               .desktop files of programs use (StartupWMClass, Icon). */
            if (!g_get_prgname()) {
                char *exe = g_file_read_link("/proc/self/exe", NULL);
                if (exe) {
                    char *base = g_path_get_basename(exe);
                    g_set_prgname(base);
                    g_free(base);
                    g_free(exe);
                }
            }
            /* GTK 3 reads the command line (only the program name is known here); GTK 4 ignores it */
            char *gtkArgv0 = (char *)(g_get_prgname() ?: "apekitten");
            char *gtkArgv[] = { gtkArgv0, NULL };
            char **gtkArgvPtr = gtkArgv;
            int gtkArgc = 1;
            g_gtkInitialized = _cr_gtk_init(&gtkArgc, &gtkArgvPtr) ? YES : NO;
            if (g_gtkInitialized) {
                _cr_install_default_style();
                /* every window takes the icon with the program's name from the icon theme, if there is one */
                if (g_get_prgname()) gtk_window_set_default_icon_name(g_get_prgname());
            }
        }
        _CRDispatchBridgeInstall();
        NSApp = [[NSApplication alloc] init];
    }
    return NSApp;
}

- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)activationPolicy {
    (void)activationPolicy;
    return YES;
}

- (void)activateIgnoringOtherApps:(BOOL)flag {
    (void)flag;
}

- (void)run {
    _CRDebugInstall();
    g_inRun = YES;
    id<NSApplicationDelegate> del = self.delegate;
    if (del && [del respondsToSelector:@selector(applicationWillFinishLaunching:)]) {
        NSNotification *willNotif = [NSNotification notificationWithName:@"NSApplicationWillFinishLaunchingNotification"
                                                                  object:self];
        [del applicationWillFinishLaunching:willNotif];
    }
    if (del && [del respondsToSelector:@selector(applicationDidFinishLaunching:)]) {
        NSNotification *notif = [NSNotification notificationWithName:@"NSApplicationDidFinishLaunchingNotification"
                                                              object:self];
        [del applicationDidFinishLaunching:notif];
    }
    if (g_gtkInitialized) {
        if (!g_mainLoop) {
            g_mainLoop = g_main_loop_new(NULL, FALSE);
        }
        _cr_signals_retain();
        g_main_loop_run(g_mainLoop);
        _cr_signals_release();
    }
    g_inRun = NO;
}

/* Ends the program: the delegate is told, then the run loop returns (-run) so that the program, which called it,
   can clean up and exit by itself. Without a running loop there is nothing to return to. */
static void _cr_terminate_now(NSApplication *app) {
    if (g_terminateDone) return;
    g_terminateDone = YES;
    id<NSApplicationDelegate> del = app.delegate;
    if (del && [del respondsToSelector:@selector(applicationWillTerminate:)]) {
        NSNotification *n = [NSNotification notificationWithName:@"NSApplicationWillTerminateNotification" object:app];
        [del applicationWillTerminate:n];
    }
    if (g_mainLoop && g_main_loop_is_running(g_mainLoop)) {
        g_main_loop_quit(g_mainLoop);
        _cr_quit_nested_loops();
    } else {
        exit(0);
    }
}

- (BOOL)isRunning {
    return (g_mainLoop && g_main_loop_is_running(g_mainLoop)) ? YES : NO;
}

/* Asks the delegate; "later" waits for replyToApplicationShouldTerminate: */
- (void)terminate:(id)sender {
    (void)sender;
    if (g_terminateAsked || g_terminateDone) return;
    g_terminateAsked = YES;
    id<NSApplicationDelegate> del = self.delegate;
    NSApplicationTerminateReply reply = NSTerminateNow;
    if (del && [del respondsToSelector:@selector(applicationShouldTerminate:)]) {
        reply = [del applicationShouldTerminate:self];
    }
    if (reply == NSTerminateCancel) {
        g_terminateAsked = NO;
        return;
    }
    if (reply == NSTerminateNow) _cr_terminate_now(self);
}

- (void)replyToApplicationShouldTerminate:(BOOL)shouldTerminate {
    if (shouldTerminate) {
        g_terminateAsked = YES;
        _cr_terminate_now(self);
    } else {
        g_terminateAsked = NO;
    }
}

- (NSWindow *)mainWindow { return _CRActiveWindow(); }
- (NSWindow *)keyWindow { return _CRActiveWindow(); }
- (NSArray<NSWindow *> *)windows { return @[]; }
- (NSAppearance *)effectiveAppearance { return [NSAppearance currentAppearance]; }

static NSAppearance *g_appAppearance = nil;
extern void _crb_set_appearance(int dark); /* backend/_crb_theme.h */

- (NSAppearance *)appearance { return g_appAppearance; }

/* nil follows the desktop; a light or dark name pins the theme variant of the whole program (GTK has one theme
   for all windows, so there is no appearance of a single window) */
- (void)setAppearance:(NSAppearance *)appearance {
    g_appAppearance = appearance;
    NSString *name = [appearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    _crb_set_appearance(name == nil ? -1 : ([name isEqualToString:NSAppearanceNameDarkAqua] ? 1 : 0));
}
- (NSEvent *)currentEvent { return _CRCurrentEvent(); }
- (BOOL)isActive { return YES; }
static void _cr_about_destroyed_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    *(GtkWidget **)user_data = NULL;
}

static gboolean _cr_about_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer ud) {
    (void)c; (void)keycode; (void)state;
    if (keyval == GDK_KEY_Escape) {
        gtk_window_close(GTK_WINDOW(ud));
        return TRUE;
    }
    return FALSE;
}

static void _cr_buf_insert(GtkTextBuffer *buf, GtkTextTag *boldTag, BOOL bold, const char *s, gssize len) {
    if (len == 0) return;
    GtkTextIter end;
    gtk_text_buffer_get_end_iter(buf, &end);
    if (bold && boldTag) {
        gtk_text_buffer_insert_with_tags(buf, &end, s, len, boldTag, NULL);
    } else {
        gtk_text_buffer_insert(buf, &end, s, len);
    }
}

/* A minimal RTF reader for Credits.rtf. It gives the plain text and the bold and italic runs (both scoped to their
   group, \b0 \i0 \plain end them); it understands \uN with its fallback characters (\ucN, default 1, \uc0 none; a
   fallback is plain text or one \'hh), UTF-16 surrogate pairs in two \u escapes, \'hh (Windows 1252), the special
   characters (\~ \- \_ \emdash \endash \bullet \lquote \rquote \ldblquote \rdblquote \tab \par \line ...), and skips the
   groups \*, \fonttbl, \colortbl, \stylesheet, \info and \pict. Fonts, colours, sizes and alignment are ignored. */
typedef struct {
    BOOL bold, italic;
    int uc; /* the number of fallback characters after \uN */
} _CRRTFState;

typedef struct {
    GString *text;
    NSUInteger count; /* characters in `text` */
    NSMutableArray<NSValue *> *bold, *italic;
    uint32_t high; /* a high surrogate which waits for its low one */
} _CRRTFOut;

static void _cr_rtf_add_run(NSMutableArray<NSValue *> *runs, NSUInteger pos, NSUInteger n) {
    NSValue *last = runs.lastObject;
    if (last && last.rangeValue.location + last.rangeValue.length == pos) {
        runs[runs.count - 1] = [NSValue valueWithRange:NSMakeRange(last.rangeValue.location, last.rangeValue.length + n)];
    } else {
        [runs addObject:[NSValue valueWithRange:NSMakeRange(pos, n)]];
    }
}

static void _cr_rtf_emit_char(_CRRTFOut *o, const _CRRTFState *st, gunichar c);

/* Appends valid UTF-8 */
static void _cr_rtf_emit(_CRRTFOut *o, const _CRRTFState *st, const char *s, gssize len) {
    if (len < 0) len = (gssize)strlen(s);
    if (len == 0) return;
    if (o->high) { /* a high surrogate without its low one */
        o->high = 0;
        _cr_rtf_emit_char(o, st, 0xFFFD);
    }
    NSUInteger n = (NSUInteger)g_utf8_strlen(s, len);
    if (st->bold) _cr_rtf_add_run(o->bold, o->count, n);
    if (st->italic) _cr_rtf_add_run(o->italic, o->count, n);
    g_string_append_len(o->text, s, len);
    o->count += n;
}

static void _cr_rtf_emit_char(_CRRTFOut *o, const _CRRTFState *st, gunichar c) {
    if (!g_unichar_validate(c) || c == 0) c = 0xFFFD;
    char u8[8];
    gint n = g_unichar_to_utf8(c, u8);
    _cr_rtf_emit(o, st, u8, n);
}

/* \'hh: Windows 1252 (what the RTF files of macOS declare with \ansicpg1252); 0x80..0x9f differ from Latin 1 */
static gunichar _cr_rtf_cp1252(uint8_t b) {
    static const gunichar high[32] = {
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
    };
    return (b >= 0x80 && b < 0xA0) ? high[b - 0x80] : b;
}

static BOOL _cr_rtf_is_alpha(uint8_t c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }

/* The first index after `count` fallback characters of a \uN, from `i`: a fallback is one byte of text or one \'hh;
   line ends are not text; a group edge or any other control word ends the fallback, nothing more is skipped */
static NSUInteger _cr_rtf_skip_fallback(const uint8_t *b, NSUInteger i, NSUInteger len, int count) {
    while (count > 0 && i < len) {
        uint8_t c = b[i];
        if (c == '\r' || c == '\n') { i++; continue; }
        if (c == '{' || c == '}') break;
        if (c == '\\') {
            if (i + 1 < len && b[i + 1] == '\'') {
                i = MIN(i + 4, len);
            } else {
                break;
            }
        } else {
            i++;
        }
        count--;
    }
    return i;
}

NSString *_CRRTFParse(const uint8_t *bytes, NSUInteger len, NSArray<NSValue *> **boldRanges, NSArray<NSValue *> **italicRanges) {
    static const struct { const char *word; gunichar c; } specials[] = {
        { "emdash", 0x2014 }, { "endash", 0x2013 }, { "emspace", 0x2003 }, { "enspace", 0x2002 }, { "bullet", 0x2022 },
        { "lquote", 0x2018 }, { "rquote", 0x2019 }, { "ldblquote", 0x201C }, { "rdblquote", 0x201D }, { "tab", '\t' },
        { "par", '\n' }, { "line", '\n' },
    };
    _CRRTFOut o = { g_string_new(NULL), 0, [NSMutableArray array], [NSMutableArray array], 0 };
    _CRRTFState cur = { NO, NO, 1 }, stack[64];
    int depth = 0, skipDepth = 0;
    NSUInteger i = 0;
    while (i < len) {
        uint8_t c = bytes[i];
        if (c == '{') {
            if (depth < 64) stack[depth] = cur;
            depth++;
            i++;
            if (skipDepth == 0 && i < len && bytes[i] == '\\') {
                if ((i + 1 < len && bytes[i + 1] == '*') ||
                    (i + 8 <= len && memcmp(bytes + i, "\\fonttbl", 8) == 0) ||
                    (i + 9 <= len && memcmp(bytes + i, "\\colortbl", 9) == 0) ||
                    (i + 11 <= len && memcmp(bytes + i, "\\stylesheet", 11) == 0) ||
                    (i + 5 <= len && memcmp(bytes + i, "\\info", 5) == 0) ||
                    (i + 5 <= len && memcmp(bytes + i, "\\pict", 5) == 0)) {
                    skipDepth = depth;
                }
            }
            continue;
        }
        if (c == '}') {
            if (skipDepth == depth) skipDepth = 0;
            if (depth > 0) {
                depth--;
                if (depth < 64) cur = stack[depth];
            }
            i++;
            continue;
        }
        if (skipDepth > 0) {
            /* an escaped brace does not end the skipped group */
            i += (c == '\\' && i + 1 < len && (bytes[i + 1] == '{' || bytes[i + 1] == '}' || bytes[i + 1] == '\\')) ? 2 : 1;
            continue;
        }
        if (c == '\r' || c == '\n') { i++; continue; }
        if (c != '\\') {
            NSUInteger start = i;
            while (i < len && bytes[i] != '\\' && bytes[i] != '{' && bytes[i] != '}' && bytes[i] != '\r' && bytes[i] != '\n') i++;
            if (g_utf8_validate((const char *)(bytes + start), (gssize)(i - start), NULL)) {
                _cr_rtf_emit(&o, &cur, (const char *)(bytes + start), (gssize)(i - start));
            } else {
                for (NSUInteger k = start; k < i; k++) _cr_rtf_emit_char(&o, &cur, _cr_rtf_cp1252(bytes[k]));
            }
            continue;
        }
        i++; /* the backslash */
        if (i >= len) break;
        uint8_t next = bytes[i];
        if (!_cr_rtf_is_alpha(next)) {
            i++;
            switch (next) {
            case '\n': case '\r':
                if (next == '\r' && i < len && bytes[i] == '\n') i++;
                _cr_rtf_emit(&o, &cur, "\n", 1);
                break;
            case '\\': case '{': case '}': {
                char lit = (char)next;
                _cr_rtf_emit(&o, &cur, &lit, 1);
                break;
            }
            case '\'':
                if (i + 1 < len && g_ascii_isxdigit(bytes[i]) && g_ascii_isxdigit(bytes[i + 1])) {
                    char hex[3] = { (char)bytes[i], (char)bytes[i + 1], 0 };
                    _cr_rtf_emit_char(&o, &cur, _cr_rtf_cp1252((uint8_t)strtoul(hex, NULL, 16)));
                    i += 2;
                }
                break;
            case '~': _cr_rtf_emit_char(&o, &cur, 0x00A0); break; /* no-break space */
            case '-': _cr_rtf_emit_char(&o, &cur, 0x00AD); break; /* optional hyphen */
            case '_': _cr_rtf_emit_char(&o, &cur, 0x2011); break; /* no-break hyphen */
            default: break; /* \* outside a group start, \| \: ...: nothing */
            }
            continue;
        }
        char word[32];
        NSUInteger wlen = 0;
        while (i < len && _cr_rtf_is_alpha(bytes[i])) {
            if (wlen < sizeof(word) - 1) word[wlen++] = (char)bytes[i];
            i++;
        }
        word[wlen] = 0;
        BOOL hasParam = NO;
        long param = 0;
        if (i < len && (bytes[i] == '-' || (bytes[i] >= '0' && bytes[i] <= '9'))) {
            hasParam = YES;
            BOOL neg = (bytes[i] == '-');
            if (neg) i++;
            while (i < len && bytes[i] >= '0' && bytes[i] <= '9') {
                if (param < 100000000) param = param * 10 + (bytes[i] - '0');
                i++;
            }
            if (neg) param = -param;
        }
        if (i < len && bytes[i] == ' ') i++; /* the delimiter */
        if (strcmp(word, "b") == 0) {
            cur.bold = (!hasParam || param != 0);
        } else if (strcmp(word, "i") == 0) {
            cur.italic = (!hasParam || param != 0);
        } else if (strcmp(word, "plain") == 0) {
            cur.bold = cur.italic = NO;
        } else if (strcmp(word, "uc") == 0 && hasParam) {
            cur.uc = param < 0 ? 0 : (int)MIN(param, 16L);
        } else if (strcmp(word, "u") == 0 && hasParam) {
            uint32_t code = (uint32_t)(param < 0 ? param + 65536 : param);
            if (code >= 0xD800 && code <= 0xDBFF) {
                if (o.high) { /* two high surrogates in a row */
                    o.high = 0;
                    _cr_rtf_emit_char(&o, &cur, 0xFFFD);
                }
                o.high = code;
            } else if (code >= 0xDC00 && code <= 0xDFFF) {
                gunichar uc = 0xFFFD;
                if (o.high) uc = 0x10000 + (((o.high - 0xD800) << 10) | (code - 0xDC00));
                o.high = 0;
                _cr_rtf_emit_char(&o, &cur, uc);
            } else {
                _cr_rtf_emit_char(&o, &cur, code);
            }
            i = _cr_rtf_skip_fallback(bytes, i, len, cur.uc);
        } else {
            for (NSUInteger k = 0; k < sizeof(specials) / sizeof(specials[0]); k++) {
                if (strcmp(word, specials[k].word) == 0) {
                    _cr_rtf_emit_char(&o, &cur, specials[k].c);
                    break;
                }
            }
        }
    }
    if (o.high) {
        o.high = 0;
        _cr_rtf_emit_char(&o, &cur, 0xFFFD);
    }
    if (boldRanges) *boldRanges = o.bold;
    if (italicRanges) *italicRanges = o.italic;
    NSString *result = @(o.text->str);
    g_string_free(o.text, TRUE);
    return result;
}

/* Puts the credits of an RTF document into the text buffer, the bold and italic runs with their tags */
static void _cr_about_load_rtf(GtkTextBuffer *buf, GtkTextTag *boldTag, GtkTextTag *italicTag, const uint8_t *bytes,
                               NSUInteger len) {
    NSArray<NSValue *> *bold = nil, *italic = nil;
    NSString *text = _CRRTFParse(bytes, len, &bold, &italic);
    gtk_text_buffer_set_text(buf, [text UTF8String], -1);
    NSArray<NSValue *> *runs[2] = { bold, italic };
    GtkTextTag *tags[2] = { boldTag, italicTag };
    for (int k = 0; k < 2; k++) {
        if (!tags[k]) continue;
        for (NSValue *v in runs[k]) {
            GtkTextIter from, to;
            gtk_text_buffer_get_iter_at_offset(buf, &from, (gint)v.rangeValue.location);
            gtk_text_buffer_get_iter_at_offset(buf, &to, (gint)(v.rangeValue.location + v.rangeValue.length));
            gtk_text_buffer_apply_tag(buf, tags[k], &from, &to);
        }
    }
}

/* Custom About panel matching macOS: app icon, bold name, version, single scrollable credits view (no tabs), copyright */
- (void)orderFrontStandardAboutPanelWithOptions:(NSDictionary *)options {
    static GtkWidget *dialog;
    if (dialog) {
        gtk_window_present(GTK_WINDOW(dialog));
        return;
    }
    dialog = _cr_gtk_window_new();
    gtk_window_set_title(GTK_WINDOW(dialog), "");
    gtk_window_set_resizable(GTK_WINDOW(dialog), FALSE);
    gtk_window_set_default_size(GTK_WINDOW(dialog), 320, 380);
    g_signal_connect(dialog, "destroy", G_CALLBACK(_cr_about_destroyed_cb), &dialog);
    GtkEventController *keys = _cr_gtk_add_key(dialog, GTK_PHASE_BUBBLE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_about_key_cb), dialog);

    GtkWidget *vbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    _cr_gtk_set_child(dialog, vbox);

    /* Top header: icon, app name, version */
    GtkWidget *header = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
    gtk_widget_set_margin_top(header, 16);
    gtk_widget_set_margin_bottom(header, 12);
    gtk_widget_set_margin_start(header, 16);
    gtk_widget_set_margin_end(header, 16);
    gtk_widget_set_halign(header, GTK_ALIGN_CENTER);
    if (g_get_prgname()) {
        GtkWidget *icon = _cr_gtk_image_new_icon(g_get_prgname(), 64);
        gtk_widget_set_margin_bottom(icon, 6);
        _cr_gtk_box_append(header, icon);
    }
    NSString *name = options[@"ApplicationName"];
    if (!name && g_get_prgname()) name = @(g_get_prgname());
    if (name.length > 0) {
        GtkWidget *nameLbl = gtk_label_new([name UTF8String]);
        _cr_gtk_add_class(nameLbl, "cr-about-title");
        _cr_gtk_box_append(header, nameLbl);
    }
    NSString *version = options[@"ApplicationVersion"] ?: options[@"Version"];
    if (version.length > 0) {
        NSString *verText = [NSString stringWithFormat:@"Version %@", version];
        GtkWidget *verLbl = gtk_label_new([verText UTF8String]);
        _cr_gtk_add_class(verLbl, "cr-about-version");
        _cr_gtk_box_append(header, verLbl);
    }
    _cr_gtk_box_append(vbox, header);

    /* Middle scrollable credits view (single view, no tabs) */
    GtkTextBuffer *buf = gtk_text_buffer_new(NULL);
    GtkTextTag *boldTag = gtk_text_buffer_create_tag(buf, "bold", "weight", PANGO_WEIGHT_BOLD, NULL);
    GtkTextTag *italicTag = gtk_text_buffer_create_tag(buf, "italic", "style", PANGO_STYLE_ITALIC, NULL);
    id credits = options[@"Credits"];
    NSString *creditsStr = [credits isKindOfClass:[NSString class]] ? credits : ([credits respondsToSelector:@selector(string)] ? [credits string] : nil);
    NSString *rtfPath = (!creditsStr.length) ? [[NSBundle mainBundle] pathForResource:@"Credits" ofType:@"rtf"] : nil;
    NSData *rtfData = rtfPath ? [NSData dataWithContentsOfFile:rtfPath] : nil;
    if (rtfData.length > 0) {
        _cr_about_load_rtf(buf, boldTag, italicTag, (const uint8_t *)rtfData.bytes, rtfData.length);
    } else if (creditsStr.length > 0) {
        _cr_buf_insert(buf, boldTag, NO, [creditsStr UTF8String], -1);
    } else {
        NSArray *sections = options[@"CreditSections"];
        if ([sections isKindOfClass:[NSArray class]]) {
            for (NSDictionary *section in sections) {
                NSString *title = section[@"title"];
                NSArray *names = section[@"names"];
                if (!title || ![names isKindOfClass:[NSArray class]]) continue;
                _cr_buf_insert(buf, boldTag, YES, [title UTF8String], -1);
                _cr_buf_insert(buf, boldTag, NO, "\n\n", 2);
                for (NSString *n in names) {
                    _cr_buf_insert(buf, boldTag, NO, "    ", 4);
                    _cr_buf_insert(buf, boldTag, NO, [n UTF8String], -1);
                    _cr_buf_insert(buf, boldTag, NO, "\n", 1);
                }
                _cr_buf_insert(buf, boldTag, NO, "\n", 1);
            }
        }
        NSString *license = options[@"License"];
        if (license.length > 0) {
            _cr_buf_insert(buf, boldTag, NO, [license UTF8String], -1);
        }
    }

    if (gtk_text_buffer_get_char_count(buf) > 0) {
        _cr_gtk_box_append(vbox, gtk_separator_new(GTK_ORIENTATION_HORIZONTAL));
        GtkWidget *tv =gtk_text_view_new_with_buffer(buf);
        gtk_text_view_set_editable(GTK_TEXT_VIEW(tv), FALSE);
        gtk_text_view_set_cursor_visible(GTK_TEXT_VIEW(tv), FALSE);
        gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(tv), GTK_WRAP_WORD_CHAR);
        gtk_text_view_set_left_margin(GTK_TEXT_VIEW(tv), 14);
        gtk_text_view_set_right_margin(GTK_TEXT_VIEW(tv), 14);
        gtk_text_view_set_top_margin(GTK_TEXT_VIEW(tv), 10);
        gtk_text_view_set_bottom_margin(GTK_TEXT_VIEW(tv), 10);
        _cr_gtk_add_class(tv, "cr-about-credits");

        GtkWidget *sw = _cr_gtk_scrolled_new();
        gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(sw), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
        gtk_scrolled_window_set_min_content_height(GTK_SCROLLED_WINDOW(sw), 170);
        gtk_widget_set_vexpand(sw, TRUE);
        gtk_widget_set_hexpand(sw, TRUE);
        _cr_gtk_set_child(sw, tv);
        _cr_gtk_box_append(vbox, sw);
    }
    g_object_unref(buf);

    /* Bottom copyright */
    NSString *copyright = options[@"Copyright"];
    if (copyright.length > 0) {
        _cr_gtk_box_append(vbox, gtk_separator_new(GTK_ORIENTATION_HORIZONTAL));
        GtkWidget *cpLbl = gtk_label_new([copyright UTF8String]);
        _cr_gtk_add_class(cpLbl, "cr-about-copyright");
        _cr_gtk_label_set_wrap(cpLbl, TRUE, PANGO_WRAP_WORD); /* the default mode */
        gtk_label_set_justify(GTK_LABEL(cpLbl), GTK_JUSTIFY_CENTER);
        gtk_label_set_max_width_chars(GTK_LABEL(cpLbl), 44);
        gtk_widget_set_margin_top(cpLbl, 10);
        gtk_widget_set_margin_bottom(cpLbl, 12);
        gtk_widget_set_margin_start(cpLbl, 16);
        gtk_widget_set_margin_end(cpLbl, 16);
        _cr_gtk_box_append(vbox, cpLbl);
    }

    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l; l = l->next) {
        GtkWindow *w = GTK_WINDOW(l->data);
        BOOL active = gtk_window_is_active(w) && w != GTK_WINDOW(dialog);
        if (active) gtk_window_set_transient_for(GTK_WINDOW(dialog), w);
        if (active) break;
    }
    _cr_gtk_toplevels_free(tops);
    gtk_window_set_focus(GTK_WINDOW(dialog), NULL);
    gtk_window_present(GTK_WINDOW(dialog));
}

- (void)endSheet:(NSWindow *)sheetWindow {
    [self endSheet:sheetWindow returnCode:NSModalResponseStop];
}

/* The older sheet API, which names no parent */
- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSInteger)returnCode {
    NSWindow *parent = _CRSheetParent(sheetWindow);
    if (parent) [parent endSheet:sheetWindow returnCode:returnCode];
    else [sheetWindow close];
}

- (NSInteger)runModalForWindow:(NSWindow *)window {
    [window makeKeyAndOrderFront:nil];
    return NSModalResponseOK;
}

- (void)stopModal {}
- (void)stopModalWithCode:(NSInteger)returnCode { (void)returnCode; }

/* The first object that answers an action with no target, along the responder chain from a responder (a view,
   its controller, the views above it) up to the window, which is left to the caller */
static id _cr_find_in_chain(NSResponder *responder, SEL action) {
    for (int depth = 0; responder && depth < 128; depth++, responder = responder.nextResponder) {
        if ([responder isKindOfClass:[NSWindow class]]) break;
        if ([responder respondsToSelector:action]) return responder;
    }
    return nil;
}

static id _cr_find_in_window_and_app(NSWindow *window, SEL action) {
    if (window) {
        if ([window respondsToSelector:action]) return window;
        id wd = window.delegate;
        if (wd && [wd respondsToSelector:action]) return wd;
    }
    if ([NSApp respondsToSelector:action]) return NSApp;
    id ad = NSApp.delegate;
    if (ad && [ad respondsToSelector:action]) return ad;
    return nil;
}

/* As in AppKit, an item of a context menu starts the chain at the view the menu was opened on */
id _CRTargetForAction(SEL action, NSView *contextView) {
    if (!action) return nil;
    if (!contextView) return [NSApp targetForAction:action];
    return _cr_find_in_chain(contextView, action) ?: _cr_find_in_window_and_app(contextView.window, action);
}

/* For the menu bar and the like, whose chain starts at the first responder. ApeKitten does not always know the
   first responder, so when its chain has no answer the views are searched from the content view down. */
static id _cr_find_in_views(NSView *view, SEL action, int depth) {
    if (!view || depth > 64) return nil;
    for (NSViewController *vc = [view _owningController]; vc; vc = vc.parentViewController) {
        if ([vc respondsToSelector:action]) return vc;
    }
    if ([view respondsToSelector:action] &&
        !([view respondsToSelector:@selector(_crSkipAsFallbackTargetForAction:)] &&
          [view _crSkipAsFallbackTargetForAction:action])) {
        return view;
    }
    for (NSView *sub in view.subviews) {
        id found = _cr_find_in_views(sub, action, depth + 1);
        if (found) return found;
    }
    return nil;
}

- (id)targetForAction:(SEL)action {
    if (!action) return nil;
    NSWindow *window = _CRActiveWindow();
    if (window) {
        id found = _cr_find_in_chain(window.firstResponder, action);
        if (found) return found;
        if (window.contentViewController && [window.contentViewController respondsToSelector:action]) {
            return window.contentViewController;
        }
        found = _cr_find_in_views(window.contentView, action, 0);
        if (found) return found;
    }
    return _cr_find_in_window_and_app(window, action);
}

- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender {
    if (!action) return NO;
    id receiver = target ?: [self targetForAction:action];
    if (receiver && [receiver respondsToSelector:action]) {
        [receiver performSelector:action withObject:sender];
        return YES;
    }
    return NO;
}

@end

/* --- GTK4 modal NSAlert (custom modal GtkWindow with nested GMainLoop) --- */

typedef struct {
    GMainLoop *loop;
    NSModalResponse response;
    NSModalResponse escapeResponse; /* 0: Escape does nothing */
    NSModalResponse closeResponse;
} _CRAlertModalState;

/* An alert shown as a sheet: a window of its own, attached like any other sheet. What Escape and the window
   manager's close answer is kept on its GTK window. */
@interface _CRAlertPanel : NSWindow
@end

static NSModalResponse _cr_alert_panel_response(NSWindow *panel, const char *key) {
    return (NSModalResponse)(intptr_t)g_object_get_data(G_OBJECT([panel _gtkWindowWidget]), key);
}

@implementation _CRAlertPanel
- (void)performClose:(id)sender {
    (void)sender;
    [self.sheetParent endSheet:self returnCode:_cr_alert_panel_response(self, "apekitten-alert-close")];
}
@end

static void _cr_alert_sheet_clicked_cb(GtkButton *btn, gpointer user_data) {
    _CRAlertPanel *panel = (__bridge _CRAlertPanel *)user_data; /* keeps it alive until this returns */
    NSModalResponse resp = (NSModalResponse)(intptr_t)g_object_get_data(G_OBJECT(btn), "apekitten-response-id");
    [panel.sheetParent endSheet:panel returnCode:resp];
}

static gboolean _cr_alert_sheet_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType mods, gpointer user_data) {
    (void)c; (void)keycode; (void)mods;
    if (keyval != GDK_KEY_Escape) return FALSE;
    _CRAlertPanel *panel = (__bridge _CRAlertPanel *)user_data;
    NSModalResponse resp = _cr_alert_panel_response(panel, "apekitten-alert-escape");
    if (resp) [panel.sheetParent endSheet:panel returnCode:resp];
    return TRUE;
}

static void _cr_alert_button_clicked_cb(GtkButton *btn, gpointer user_data) {
    _CRAlertModalState *state = (_CRAlertModalState *)user_data;
    gpointer respPtr = g_object_get_data(G_OBJECT(btn), "apekitten-response-id");
    state->response = (NSModalResponse)(intptr_t)respPtr;
    if (state->loop && g_main_loop_is_running(state->loop)) {
        g_main_loop_quit(state->loop);
    }
}

static gboolean _cr_alert_close_request_cb(GtkWindow *win, gpointer user_data) {
    (void)win;
    _CRAlertModalState *state = (_CRAlertModalState *)user_data;
    state->response = state->closeResponse;
    if (state->loop && g_main_loop_is_running(state->loop)) {
        g_main_loop_quit(state->loop);
    }
    /* Return TRUE so GTK does not destroy the window before runModal calls gtk_window_destroy(). */
    return TRUE;
}

static gboolean _cr_alert_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType mods, gpointer user_data) {
    (void)c; (void)keycode; (void)mods;
    if (keyval == GDK_KEY_Escape) {
        _CRAlertModalState *state = (_CRAlertModalState *)user_data;
        if (!state->escapeResponse) return TRUE;
        state->response = state->escapeResponse;
        if (state->loop && g_main_loop_is_running(state->loop)) {
            g_main_loop_quit(state->loop);
        }
        return TRUE;
    }
    return FALSE;
}

/* A left aligned text of an alert, wrapped to the alert's width instead of widening it */
static GtkWidget *_cr_alert_label(const char *text) {
    GtkWidget *label = gtk_label_new(text);
    gtk_label_set_xalign(GTK_LABEL(label), 0.0f);
    _cr_gtk_label_set_wrap(label, TRUE, PANGO_WRAP_WORD_CHAR);
    gtk_label_set_max_width_chars(GTK_LABEL(label), 1);
    return label;
}

@implementation NSAlert {
    char **_buttonTitles;
    NSUInteger _buttonCount;
    NSUInteger _buttonCapacity;
    NSButton *_suppressionButton;
}

- (void)dealloc {
    for (NSUInteger i = 0; i < _buttonCount; i++) {
        free(_buttonTitles[i]);
    }
    free(_buttonTitles);
}

- (id)addButtonWithTitle:(NSString *)title {
    const char *cstr = title ? [title UTF8String] : "";
    if (_buttonCount == _buttonCapacity) {
        NSUInteger newCap = _buttonCapacity ? _buttonCapacity * 2 : 4;
        char **next = (char **)realloc(_buttonTitles, newCap * sizeof(char *));
        if (!next) {
            return nil;
        }
        _buttonTitles = next;
        _buttonCapacity = newCap;
    }
    _buttonTitles[_buttonCount++] = strdup(cstr);
    return nil;
}

- (NSModalResponse)runModal {
    [NSApplication sharedApplication];

    const char *msg = self.messageText ? [self.messageText UTF8String] : "";
    const char *info = self.informativeText ? [self.informativeText UTF8String] : NULL;

    if (!g_gtkInitialized) {
        fprintf(stderr, "[AppKit] No display available; NSAlert fallback: %s\n", msg);
        return NSAlertFirstButtonReturn;
    }

    GtkWidget *dialog = _cr_gtk_window_new();
    gtk_window_set_modal(GTK_WINDOW(dialog), TRUE);
    gtk_window_set_resizable(GTK_WINDOW(dialog), FALSE);
    gtk_window_set_title(GTK_WINDOW(dialog), ""); /* an alert has no title */
    NSWindow *parentWin = _CRActiveWindow();
    GtkWidget *parentGtk = parentWin ? [parentWin _gtkWindowWidget] : NULL;
    if (parentGtk && gtk_widget_get_visible(parentGtk)) {
        gtk_window_set_transient_for(GTK_WINDOW(dialog), GTK_WINDOW(parentGtk));
        /* over a sheet, the alert has to be in the sheet's group to block it */
        if (gtk_window_has_group(GTK_WINDOW(parentGtk))) {
            gtk_window_group_add_window(gtk_window_get_group(GTK_WINDOW(parentGtk)), GTK_WINDOW(dialog));
        }
    }

    _CRAlertModalState state = { g_main_loop_new(NULL, FALSE), NSAlertFirstButtonReturn,
                                 [self _escapeResponse], [self _closeResponse] };
    [self _buildContentIn:dialog title:msg info:info clicked:G_CALLBACK(_cr_alert_button_clicked_cb) data:&state
                 appendTo:NULL];
    g_object_set_data(G_OBJECT(dialog), "apekitten-alert-state", &state);

    _cr_gtk_window_connect_close(dialog, _cr_alert_close_request_cb, &state);
    GtkEventController *keyCtrl = _cr_gtk_add_key(dialog, GTK_PHASE_BUBBLE);
    g_signal_connect(keyCtrl, "key-pressed", G_CALLBACK(_cr_alert_key_cb), &state);

    gtk_window_present(GTK_WINDOW(dialog));
    BOOL wasTerminating = _CRApplicationIsTerminating();
    _CRNestedLoopRun(state.loop);
    /* the loop was quit by termination, not by a button: no answer was given */
    if (!wasTerminating && _CRApplicationIsTerminating()) state.response = NSModalResponseAbort;
    g_main_loop_unref(state.loop);
    _cr_gtk_window_destroy(dialog);

    while (g_main_context_pending(NULL)) {
        g_main_context_iteration(NULL, FALSE);
    }

    return state.response;
}

/* Escape presses "Cancel", or the only button; other choices are not made for the user */
- (NSModalResponse)_escapeResponse {
    for (NSUInteger i = 0; i < _buttonCount; i++) {
        if (strcmp(_buttonTitles[i], "Cancel") == 0) return NSAlertFirstButtonReturn + (NSInteger)i;
    }
    return _buttonCount <= 1 ? NSAlertFirstButtonReturn : 0;
}

/* The window manager's close cannot be ignored: Cancel, or else the last button */
- (NSModalResponse)_closeResponse {
    NSModalResponse resp = [self _escapeResponse];
    return resp ? resp : NSAlertFirstButtonReturn + (NSInteger)_buttonCount - 1;
}

/* The icon, texts and buttons: the child of "box", or of the window when there is no box */
- (void)_buildContentIn:(GtkWidget *)dialog title:(const char *)msg info:(const char *)info
                clicked:(GCallback)clicked data:(gpointer)data appendTo:(GtkWidget *)box {
    g_object_set_data_full(G_OBJECT(dialog), "apekitten-alert-primary", g_strdup(msg), g_free);
    g_object_set_data_full(G_OBJECT(dialog), "apekitten-alert-secondary", g_strdup(info ? info : ""), g_free);

    /* As in macOS: a narrow column with the texts, the checkbox and buttons as wide as the alert */
    GtkWidget *vbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 16);
    gtk_widget_set_size_request(vbox, 260, -1);
    gtk_widget_set_margin_top(vbox, 16);
    gtk_widget_set_margin_bottom(vbox, 16);
    gtk_widget_set_margin_start(vbox, 16);
    gtk_widget_set_margin_end(vbox, 16);

    /* only a critical alert has an icon */
    if (self.alertStyle == NSAlertStyleCritical) {
        GtkWidget *icon = _cr_gtk_image_new_icon("dialog-warning", 48);
        gtk_widget_set_halign(icon, GTK_ALIGN_START);
        _cr_gtk_box_append(vbox, icon);
    }

    GtkWidget *textBox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
    GtkWidget *titleLabel = _cr_alert_label(msg);
    PangoAttrList *attrs = pango_attr_list_new();
    pango_attr_list_insert(attrs, pango_attr_weight_new(PANGO_WEIGHT_BOLD));
    gtk_label_set_attributes(GTK_LABEL(titleLabel), attrs);
    pango_attr_list_unref(attrs);
    _cr_gtk_box_append(textBox, titleLabel);
    if (info && info[0] != '\0') {
        _cr_gtk_box_append(textBox, _cr_alert_label(info));
    }
    _cr_gtk_box_append(vbox, textBox);

    if (self.showsSuppressionButton) {
        GtkWidget *check = [self.suppressionButton _gtkWidget];
        if (check) {
            /* the alert keeps its checkbox, which may still be in the window it was shown in before */
            GtkWidget *previous = gtk_widget_get_parent(check);
            if (previous) _cr_gtk_box_remove(previous, check);
            GtkWidget *label = _cr_gtk_get_child(check);
            if (GTK_IS_LABEL(label)) gtk_label_set_max_width_chars(GTK_LABEL(label), 30);
            _cr_gtk_box_append(vbox, check);
        }
    }

    /* One button fills the width. Two share it, with the first (default) one at the right. More are stacked. */
    NSUInteger count = _buttonCount ? _buttonCount : 1;
    GtkWidget *btnBox = gtk_box_new(count > 2 ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_box_set_homogeneous(GTK_BOX(btnBox), TRUE);

    GtkWidget *defaultBtn = NULL;
    for (NSUInteger i = 0; i < count; i++) {
        GtkWidget *btn = gtk_button_new_with_label(_buttonCount ? _buttonTitles[i] : "OK");
        _cr_gtk_add_class(btn, "cr-alert-button");
        gtk_widget_set_hexpand(btn, TRUE);
        g_object_set_data(G_OBJECT(btn), "apekitten-response-id",
                          (gpointer)(intptr_t)(NSAlertFirstButtonReturn + (NSInteger)i));
        g_signal_connect(btn, "clicked", clicked, data);
        if (count == 2) _cr_gtk_box_prepend(btnBox, btn);
        else _cr_gtk_box_append(btnBox, btn);
        if (i == 0) defaultBtn = btn;
    }
    _cr_gtk_add_class(defaultBtn, "suggested-action");

    _cr_gtk_box_append(vbox, btnBox);
    if (box) _cr_gtk_box_append(box, vbox);
    else _cr_gtk_set_child(dialog, vbox);

    /* Return presses the default button, so it has the focus, not the checkbox or another button */
    _cr_gtk_window_set_default(dialog, defaultBtn);
#if CR_GTK == 3
    /* GTK 3 builds the chain of focus children (where Tab goes on from) only with gtk_widget_grab_focus */
    gtk_widget_grab_focus(defaultBtn);
#else
    gtk_window_set_focus(GTK_WINDOW(dialog), defaultBtn);
#endif
}

/* As a sheet the alert returns at once, and the handler runs when a button is pressed */
- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse returnCode))handler {
    [NSApplication sharedApplication];
    _CRAlertPanel *panel = nil;
    if (sheetWindow && g_gtkInitialized) {
        panel = [[_CRAlertPanel alloc] initWithContentRect:NSZeroRect styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered defer:NO];
    }
    GtkWidget *dialog = [panel _gtkWindowWidget];
    if (!dialog) {
        NSModalResponse resp = [self runModal];
        if (handler) handler(resp);
        return;
    }
    panel.contentView = nil;
    g_object_set_data(G_OBJECT(dialog), "apekitten-alert-escape", (gpointer)(intptr_t)[self _escapeResponse]);
    g_object_set_data(G_OBJECT(dialog), "apekitten-alert-close", (gpointer)(intptr_t)[self _closeResponse]);
    [self _buildContentIn:dialog
                    title:self.messageText ? [self.messageText UTF8String] : ""
                     info:self.informativeText ? [self.informativeText UTF8String] : NULL
                  clicked:G_CALLBACK(_cr_alert_sheet_clicked_cb)
                     data:(__bridge void *)panel
                 appendTo:_cr_gtk_get_child(dialog)];
    GtkEventController *keyCtrl = _cr_gtk_add_key(dialog, GTK_PHASE_BUBBLE);
    g_signal_connect(keyCtrl, "key-pressed", G_CALLBACK(_cr_alert_sheet_key_cb), (__bridge void *)panel);
    [sheetWindow beginSheet:panel completionHandler:handler];
}

- (NSButton *)suppressionButton {
    if (!_suppressionButton) {
        _suppressionButton = [NSButton checkboxWithTitle:@"Do not show this message again" target:nil action:NULL];
    }
    return _suppressionButton;
}

@end
