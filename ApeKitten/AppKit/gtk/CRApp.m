/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The GTK side of the application (backend/_crb_app.h), the same for both versions: GTK's start and the default style,
 * the GLib main loop of -run, the loops nested in it which wait for the user, and SIGTERM/SIGINT.
 */

#import "_cr_internal_gtk.h"
#import <glib-unix.h>
#import <signal.h>
#import <stdlib.h>

extern void _CRDispatchBridgeInstall(void);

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
        "label.cr-text-label { padding-left: 2px; padding-right: 2px; }\n"
        "button.cr-borderless { padding-left: 3px; padding-right: 3px; min-width: 22px; }\n"
        /* a borderless button that is only a picture is as large as the picture, so the gaps around it are
           the ones of the layout */
        "button.cr-borderless.cr-image-only { padding-left: 0; padding-right: 0; min-width: 0; border-left-width: 0;"
        " border-right-width: 0; }\n"
        "entry.search { border-radius: 9999px; }\n"
        "button.cr-alert-button { min-height: 28px; border-radius: 9999px; }\n"
        ".cr-table-header { background-color: @theme_base_color; padding: 0; }\n"
        /* the rows are laid out by their row views: no room of the theme around them */
        ".cr-table-view { background-color: @theme_base_color; }\n"
        "list.cr-table > row { padding: 0; min-height: 0; border-width: 0; }\n"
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
        "list.cr-source-list > row { border-radius: 6px; }\n"
        "list.cr-source-list > row:selected { background-color: @theme_selected_bg_color; color: @theme_selected_fg_color; }\n"
        "list.cr-source-list > row:selected label { font-weight: bold; color: @theme_selected_fg_color; }\n"
        "list.cr-source-list > row:selected button.cr-outline-arrow { color: @theme_selected_fg_color; }\n"
        "button.cr-outline-arrow { padding: 0; min-width: 14px; min-height: 14px; margin: 0; }\n"
        /* as AppKit: the selection of a table which is not the first responder is grey, with the usual text */
        "list.cr-table:not(.cr-emphasized) > row:selected { background-image: none;"
        " background-color: alpha(@theme_text_color, 0.12); color: @theme_text_color; }\n"
        "list.cr-table:not(.cr-emphasized) > row:selected label,"
        " list.cr-table:not(.cr-emphasized) > row:selected button.cr-outline-arrow,"
        " list.cr-table:not(.cr-emphasized) > row:selected entry.cr-plain-field:not(.cr-cell-editing),"
        " list.cr-table:not(.cr-emphasized) > row:selected entry.cr-plain-field:not(.cr-cell-editing) > text"
        " { color: @theme_text_color; }\n"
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
static GMainLoop *g_mainLoop = NULL;

BOOL _crb_app_init(void) {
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
    return g_gtkInitialized;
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

static gboolean _cr_unix_signal_terminate_cb(gpointer user_data) {
    int sig = (int)(intptr_t)user_data;
    if (!_CRApplicationTerminateSignal()) {
        /* Second signal while already terminating (or waiting in a modal alert): let the default handler exit */
        signal(sig, SIG_DFL);
        raise(sig);
        return G_SOURCE_REMOVE;
    }
    return G_SOURCE_CONTINUE;
}

static gboolean _cr_idle_block_cb(gpointer user_data) {
    void (^block)(void) = (__bridge_transfer void (^)(void))user_data;
    block();
    return G_SOURCE_REMOVE;
}

void _crb_app_perform_when_idle(void (^block)(void)) {
    g_idle_add(_cr_idle_block_cb, (__bridge_retained void *)[block copy]);
}

void _crb_app_modal_begin(void) {
    _cr_signals_retain();
}

void _crb_app_modal_end(void) {
    _cr_signals_release();
}

BOOL _crb_app_modal_wait(void) {
    g_main_context_iteration(NULL, TRUE);
    return YES;
}

void _crb_app_modal_wake(void) {
    g_main_context_wakeup(NULL);
}

void _crb_app_run(void) {
    if (!g_mainLoop) {
        g_mainLoop = g_main_loop_new(NULL, FALSE);
    }
    _cr_signals_retain();
    g_main_loop_run(g_mainLoop);
    _cr_signals_release();
}

BOOL _crb_app_is_running(void) {
    return (g_mainLoop && g_main_loop_is_running(g_mainLoop)) ? YES : NO;
}

void _crb_app_stop(void) {
    if (_crb_app_is_running()) g_main_loop_quit(g_mainLoop);
    _cr_quit_nested_loops();
}
