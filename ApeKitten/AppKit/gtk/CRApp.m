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
#import <locale.h>
#import <signal.h>
#import <stdlib.h>
#import <string.h>

extern void _CRDispatchBridgeInstall(void);

int _cr_css_error_count = 0; /* see _cr_gtk_css_load in _cr_gtk.h */

/* AppKit's regular-size controls are smaller than the GTK theme's: a push button, popup, combo box or text
   field is about 21 px tall and the system font is 13 px, where the GTK theme has 34 px controls. Windows laid
   out with Auto Layout for AppKit's metrics do not fit otherwise. Set APEKITTEN_NO_STYLE=1 to run without this. */
static void _cr_install_default_style(void) {
    if (getenv("APEKITTEN_NO_STYLE")) return;
    if (!gdk_display_get_default()) return;
    /* Measured with AppKit (the macOS 27 SDK; 22 points with the older ones): a regular push button and an editable
       text field are 24 points high with the borders, the text of a field starts 7 points from its left edge (a 13
       point line box 4 points below the top) and is as far from the bottom as the line is from the top. A push button
       is 22 + 2 of borders; a field 20 + 2 (padding on top, which moves its centred line 1 down) + 2 of borders,
       and 5 px at the sides so that the text starts at x 7 as AppKit's.
       The default size of every button, entry and spin button. The rules must not reach the window controls of the
       title bar (a CSS node "button" too: class "titlebutton" on GTK 3, "minimize", "maximize" and "close" on GTK
       4): their round shape and size are the theme's. The ":not()" adds to the specificity of the rule, so the rules
       with a class of their own below (which are meant to override these) would lose; this sheet therefore has a
       lower priority than the one below, and every rule there wins over it as before. */
    static const char *baseCss =
#if CR_GTK == 3
        "button:not(.titlebutton), entry, spinbutton { min-height: 21px; padding-top: 0; padding-bottom: 0; }\n"
        "button:not(.titlebutton) { padding-left: 8px; padding-right: 8px; min-height: 22px; }\n"
        "entry { min-height: 20px; padding-left: 5px; padding-right: 5px; padding-top: 2px; }\n";
#else
        "button:not(.minimize):not(.maximize):not(.close), entry, spinbutton"
        " { min-height: 21px; padding-top: 0; padding-bottom: 0; }\n"
        "button:not(.minimize):not(.maximize):not(.close) { padding-left: 8px; padding-right: 8px; min-height: 22px; }\n"
        "entry { min-height: 20px; padding-left: 5px; padding-right: 5px; padding-top: 2px; }\n";
#endif
    GtkCssProvider *baseProvider = gtk_css_provider_new();
    _cr_gtk_css_load(baseProvider, baseCss);
    _cr_gtk_css_install_screen(baseProvider, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION - 1);
    g_object_unref(baseProvider);
    static const char *css =
        /* (the controls too, not only by way of their window: out of one they would have the size of the desktop's font,
           and a view which is measured before it is shown would come out too large) */
        "window, .cr-control { font-size: 13px; }\n"
        /* AppKit changes the look of a control at once (focus, checked, selected, enabled); a theme fades the colours
           over ~200 ms, so a colour read right after a change (a test, a screenshot) is an in-between one. The
           controls change at once, in every theme (the overlay scrollbars keep their fade). */
        "button, button *, entry, entry *, spinbutton, spinbutton *, check, radio, switch, switch *, scale, scale *,\n"
        "combobox *, notebook header tab, menuitem, modelbutton, row, checkbutton, radiobutton, togglebutton { transition: none; }\n"
        /* the line of AppKit's label of the 13 point system font is 16 high (GTK's is 14); a label with a font of its
           own has the height of that font set by _crb_control_set_font */
        "label.cr-text-label { padding-left: 2px; padding-right: 2px; min-height: 16px; }\n"
        /* (gtk3/CRExpansionTip.m and gtk4/CRExpansionTip.m: the text lies over the one of a label, so nothing but this
           padding is around it) */
#if CR_GTK == 3
        "tooltip.cr-expansion-tip, tooltip.cr-expansion-tip * { padding: 0; margin: 0; border: none; border-radius: 0;"
        " box-shadow: none; min-height: 0; }\n"
        "tooltip.cr-expansion-tip label { padding: 1px 2px; }\n"
#else
        "popover.cr-expansion-tip, popover.cr-expansion-tip > contents { padding: 0; margin: 0; border: none; border-radius: 0;"
        " box-shadow: none; outline: none; min-height: 0; min-width: 0; }\n"
        "popover.cr-expansion-tip > contents { background: #333333; color: white; }\n"
        "popover.cr-expansion-tip label { padding: 1px 2px; }\n"
#endif
        "button.cr-borderless { padding-left: 3px; padding-right: 3px; min-width: 22px; }\n"
        /* a borderless button that is only a picture is as large as the picture, so the gaps around it are
           the ones of the layout */
        "button.cr-borderless.cr-image-only { padding-left: 0; padding-right: 0; min-width: 0; border-left-width: 0;"
        " border-right-width: 0; }\n"
        /* (one with a frame: the layout adds the padding and the least width, see _cr_button_measured) */
        "button.cr-image-only { padding-left: 0; padding-right: 0; min-width: 0; }\n"
        /* (a check box or radio button with a picture for its mark: no higher than one with the usual mark) */
        "button.cr-picture-mark { padding: 0; border-width: 0; min-width: 0; min-height: 18px; background: none;"
        " box-shadow: none; }\n"
#if CR_GTK == 4
        /* (themes make the pictures of a disabled control paler, but only those which are icons) */
        "picture.cr-points-picture:disabled { filter: opacity(0.5); }\n"
        /* (the title of a pop-up button: in a button lower than its natural height a label stops one point short of the
           middle where the difference is odd. So it may be one point higher on both sides than the room it has, which
           changes nothing in a button that is high enough.) */
        "label.cr-popup-title { margin-top: -1px; margin-bottom: -1px; }\n"
#endif
        /* (Adwaita has a line of 10 inside of a padding of 12, over which the knob of 20 reaches: in a frame lower than
           that padding nothing is left to draw in. Here a slider is as high as the knob, and has no padding to lose.
           The knob is as large as AppKit's slider across the track, 16, 14 or 12 with its border of 1, and reaches over
           a track of 2, or of 8 while a value is chosen finely.) */
        "scale.horizontal { min-height: 16px; padding-top: 0; padding-bottom: 0; }\n"
        "scale.vertical { min-width: 16px; padding-left: 0; padding-right: 0; }\n"
        "scale slider { min-width: 14px; min-height: 14px; margin: -7px; }\n"
        "scale.fine-tune slider { margin: -4px; }\n"
        "scale.horizontal.cr-slider-14 { min-height: 14px; }\n"
        "scale.vertical.cr-slider-14 { min-width: 14px; }\n"
        "scale.cr-slider-14 slider { min-width: 12px; min-height: 12px; margin: -6px; }\n"
        "scale.cr-slider-14.fine-tune slider { margin: -3px; }\n"
        "scale.horizontal.cr-slider-12 { min-height: 12px; }\n"
        "scale.vertical.cr-slider-12 { min-width: 12px; }\n"
        "scale.cr-slider-12 slider { min-width: 10px; min-height: 10px; margin: -5px; }\n"
        "scale.cr-slider-12.fine-tune slider { margin: -2px; }\n"
#if CR_GTK == 4
        /* (the focus ring, which GTK 4 draws around the track: two points outside of the knob, as in the theme) */
        "scale:focus:focus-visible > trough { outline-offset: 8px; }\n"
#endif
        "entry.search { border-radius: 9999px; }\n"
#if CR_GTK == 3
        /* (the icons of the theme, out of sight: those of the program are painted in their places, CRTextField.m) */
        "entry.cr-search-icons image { -gtk-icon-transform: translate(-10000px, 0); }\n"
#endif
        /* (the placeholder of a field: as strong as NSColor.placeholderTextColor) */
#if CR_GTK == 3
        "@define-color placeholder_text_color mix(@theme_base_color, @theme_text_color, 0.62);\n"
#else
        "entry > text > placeholder { opacity: 0.62; }\n"
#endif
        "scrolledwindow.cr-groove { border: 2px groove alpha(@theme_text_color, 0.25); }\n" /* (NSGrooveBorder) */
        "button.cr-alert-button { min-height: 28px; border-radius: 9999px; }\n"
        "checkbutton, radiobutton { min-height: 18px; padding-top: 0; padding-bottom: 0; }\n"
        "checkbutton > check, radiobutton > radio { min-height: 14px; min-width: 14px; }\n"
        /* (an indicator is as narrow as its frame; themes hide a spinner which stands still, AppKit shows it) */
        "box.cr-progress progressbar > trough, box.cr-progress progressbar > trough > progress,"
        " box.cr-progress > spinner { min-width: 0; }\n"
        "box.cr-progress > spinner { min-height: 0; }\n"
        "box.cr-progress > spinner:not(:checked) { opacity: 1; }\n"
        ".cr-toolbar-item { font-size: 11px; min-height: 0; }\n" /* (AppKit's toolbar label: 11 pt) */
        /* (a dark theme engraves the text and the picture of a button in its frame with a black shadow; these are drawn
           without that frame) */
        ".cr-toolbar-item.cr-with-icon, button.cr-circular, button.cr-picture-mark"
        " { text-shadow: none; -gtk-icon-shadow: none; }\n"
        "notebook > stack { padding-top: 4px; padding-bottom: 4px; }\n"
        "entry.cr-plain-field { border: none; box-shadow: none; outline: none; background: none; padding: 0; min-height: 0;"
        " transition: none; }\n" /* (a cell takes the colours of its row at once: the text colour does not fade) */
        /* (the text of a field of a cell in a selected row, before the look of the edit, which takes it over) */
        "entry.cr-plain-field.cr-on-emphasized, entry.cr-plain-field.cr-on-emphasized > text { color: @theme_selected_fg_color; }\n"
        "entry.cr-plain-field.cr-cell-editing { background-color: @theme_base_color; color: @theme_text_color;"
        /* (the frame of the edit is drawn inside the cell, over the text, with no border and no padding: the text of the
           edit has the position and the width it has as a label, so a text which fits a narrow column is not clipped) */
        " caret-color: @theme_text_color; border: none; border-radius: 2px; padding: 0;"
        " box-shadow: inset 0 0 0 1px @theme_selected_bg_color; }\n"
        "entry.cr-plain-field.cr-cell-editing > text { color: @theme_text_color; }\n"
        /* Selected text as AppKit draws it (field editor and text view alike, an editable field and a selectable one):
           the accent colour at 35 % on the background (NSColor.selectedTextBackgroundColor) with the text keeping its
           colour; the grey of NSColor.unemphasizedSelectedTextBackgroundColor in a window which is not active. GTK's
           own is the solid accent colour with white text. */
        "entry selection, textview selection, label selection { background-color: alpha(@theme_selected_bg_color, 0.35);"
        " color: @theme_text_color; transition: none; }\n"
        "entry:backdrop selection, textview:backdrop selection, label:backdrop selection"
        " { background-color: alpha(@theme_text_color, 0.16); color: @theme_text_color; }\n"
        ".cr-toolbar-item.cr-with-icon { background: none; border-color: transparent; box-shadow: none; padding: 0 6px; border-width: 0;"
        " min-width: 43px; min-height: 48px;" /* (the content box: 6 + 43 + 6) */
        " border-radius: 8px; transition: none; }\n" /* (AppKit's item: 48 pt high, at least 55 wide, 6 pt beside its label) */
        /* (GTK 4 gives every button with only a picture the class "image-button", which themes make 24 px wide inside
           its padding and border: a segment is as wide as it is set, see _crb_segment_set_width) */
        "box.cr-segmented > button { padding-left: 2px; padding-right: 2px; min-width: 16px; }\n"
        "button.cr-circular { padding: 0; min-width: 0; min-height: 0; border-radius: 9999px; border: none; box-shadow: none;"
        " background-image: none; background-color: alpha(currentColor, 0.12); }\n"
        "button.cr-circular:hover { background-color: alpha(currentColor, 0.2); }\n"
        /* the tab strip's colour is 5% towards white in a dark theme (10% towards black in a light one) */
        "window.cr-dark button.cr-circular { background-color: alpha(currentColor, 0.07); }\n"
        "window.cr-dark button.cr-circular:hover { background-color: alpha(currentColor, 0.2); }\n"
        /* (a round button which is on, NSButtonTypePushOnPushOff: darker than under the pointer) */
        "button.cr-circular:checked, window.cr-dark button.cr-circular:checked { background-color: alpha(currentColor, 0.3); }\n"
        "label.cr-on-emphasized { color: @theme_selected_fg_color; }\n"
        ".cr-outline-group label, label.cr-outline-group { font-weight: bold; font-size: 0.85em; opacity: 0.55; }\n"
        /* The items of a toolbar as AppKit draws them: under the pointer or pressed a faint background in the text
           colour (7 % and 14 %); the selected one on a grey rounded background (9 %, 11 % in a dark theme), its picture
           (see _crb_toolbar_item_set_selected) and its label in the accent colour; in a window which is not active no
           accent and the labels at half strength. */
        ".cr-toolbar-item.cr-with-icon:hover { background: alpha(@theme_text_color, 0.07); }\n"
        ".cr-toolbar-item.cr-with-icon:active { background: alpha(@theme_text_color, 0.14); }\n"
        ".cr-toolbar-item.cr-selected, .cr-toolbar-item.cr-selected.cr-with-icon { background: alpha(@theme_text_color, 0.09); }\n"
        "window.cr-dark .cr-toolbar-item.cr-selected, window.cr-dark .cr-toolbar-item.cr-selected.cr-with-icon"
        " { background: alpha(@theme_text_color, 0.11); }\n"
        ".cr-toolbar-item.cr-with-icon label { color: @theme_text_color; }\n"
        ".cr-toolbar-item.cr-selected.cr-with-icon:not(:backdrop) label { color: @theme_selected_bg_color; }\n"
        /* (a theme makes that colour for a background: on a dark window a lighter shade, see _cr_toolbar_accent_colour) */
        "window.cr-dark .cr-toolbar-item.cr-selected.cr-with-icon:not(:backdrop) label"
        " { color: mix(@theme_selected_bg_color, #ffffff, 0.6); }\n"
        ".cr-toolbar-item.cr-with-icon:backdrop label { opacity: 0.5; }\n"
        ".cr-about-title { font-size: 16px; font-weight: bold; }\n"
        ".cr-about-version { font-size: 11px; opacity: 0.85; }\n"
        ".cr-about-copyright { font-size: 11px; opacity: 0.85; }\n"
        "textview.cr-about-credits, textview.cr-about-credits > text { background-color: @theme_base_color; color: @theme_text_color; font-size: 12px; }\n";
    GtkCssProvider *provider = gtk_css_provider_new();
    _cr_gtk_css_load(provider, css);
    _cr_gtk_css_install_screen(provider, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(provider);
}

static void _cr_add_icon_path(char *icons) { /* frees it */
    if (g_file_test(icons, G_FILE_TEST_IS_DIR)) {
#if CR_GTK == 3
        gtk_icon_theme_append_search_path(gtk_icon_theme_get_default(), icons);
#else
        gtk_icon_theme_add_search_path(gtk_icon_theme_get_for_display(gdk_display_get_default()), icons);
#endif
    }
    g_free(icons);
}

/* The icon of the program (About panel, window icons) is that of the icon theme with its name. A program installed in a
   prefix of its own (<prefix>/bin, <prefix>/share/icons) is not in the theme's search path unless the prefix is in
   XDG_DATA_DIRS, and one which is only unpacked somewhere never is: that has its icons in the folder "icons" beside it
   (icons/hicolor/<size>/apps/<name>.png). */
static void _cr_add_program_icon_paths(void) {
    char *exe = g_file_read_link("/proc/self/exe", NULL);
    if (!exe) return;
    char *bin = g_path_get_dirname(exe);
    _cr_add_icon_path(g_build_filename(bin, "..", "share", "icons", NULL));
    _cr_add_icon_path(g_build_filename(bin, "icons", NULL));
    g_free(bin);
    g_free(exe);
}

/* AppKit leaves the locale of the C library to the program. GTK sets the user's one in every category when it starts,
   also over a number format "C" which the program had chosen for its files: it then wrote "0,5" and read "0.5" as 0.
   So GTK is told not to. But GTK needs the user's locale (the language of its texts, file names, input methods, the
   order of names), and a program written for AppKit often never calls setlocale: then it is set here, except for the
   numbers, which such a program reads and writes with a decimal point on macOS. */
static void _cr_init_locale(void) {
    static BOOL done = NO; /* (GTK warns when it is told after a start, also after one which failed) */
    if (done || _cr_gtk_is_initialized()) return;
    done = YES;
    gtk_disable_setlocale();
    const char *current = setlocale(LC_ALL, NULL);
    if (current && strcmp(current, "C") != 0) return; /* the program's choice */
    setlocale(LC_ALL, "");
    setlocale(LC_NUMERIC, "C");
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
        _cr_init_locale();
        /* GTK 3 reads the command line (only the program name is known here); GTK 4 ignores it */
        char *gtkArgv0 = (char *)(g_get_prgname() ?: "apekitten");
        char *gtkArgv[] = { gtkArgv0, NULL };
        char **gtkArgvPtr = gtkArgv;
        int gtkArgc = 1;
        g_gtkInitialized = _cr_gtk_init(&gtkArgc, &gtkArgvPtr) ? YES : NO;
        if (g_gtkInitialized) {
            _cr_install_default_style();
            _cr_add_program_icon_paths();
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

/* The iterations of a loop inside of an autorelease pool each, as NSApplication's loop has (the GLib loop has none,
   and everything a handler autoreleased stayed until the program ended). g_main_loop_run starts the loop (nothing else
   marks it as running); its first iteration runs the iterations here, which end when the loop is quit. */
static gboolean _cr_pooled_iterations_cb(gpointer user_data) {
    GMainLoop *loop = user_data;
    GMainContext *context = g_main_loop_get_context(loop);
    while (g_main_loop_is_running(loop)) {
        @autoreleasepool {
            g_main_context_iteration(context, TRUE);
        }
    }
    return G_SOURCE_REMOVE;
}

static void _cr_main_loop_run_pooled(GMainLoop *loop) {
    GMainContext *context = g_main_loop_get_context(loop);
    GSource *source = g_idle_source_new();
    g_source_set_priority(source, G_PRIORITY_HIGH);
    g_source_set_callback(source, _cr_pooled_iterations_cb, loop, NULL);
    g_source_attach(source, context);
    g_source_unref(source);
    g_main_loop_run(loop);
}

void _CRNestedLoopRun(GMainLoop *loop) {
    _cr_signals_retain();
    _CRNestedLoopRegister(loop);
    _cr_main_loop_run_pooled(loop);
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
    @autoreleasepool {
        void (^block)(void) = (__bridge_transfer void (^)(void))user_data;
        block();
    }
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

#if CR_GTK == 3
/* An open menu, or the open list of a pop-up button. It may have the focus in place of a window, and does not hear when
   another program gets it. Wayland closes the menu then; on X11 it stays open, and the window manager knows whose window
   is the active one. (A modal window has GTK's grab as well: it is no popup.) */
BOOL _cr_menu_has_focus(void) {
    GtkWidget *grab = gtk_grab_get_current();
    GtkWidget *top = grab ? gtk_widget_get_toplevel(grab) : NULL;
    if (!top || !GTK_IS_WINDOW(top) || !gtk_widget_get_mapped(top)) return NO;
    if (gtk_window_get_window_type(GTK_WINDOW(top)) != GTK_WINDOW_POPUP) return NO;
    if (_cr_gtk_is_wayland(top)) return YES;
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    GdkWindow *active = gdk_screen_get_active_window(gtk_widget_get_screen(top));
    G_GNUC_END_IGNORE_DEPRECATIONS
    BOOL other = active && gdk_window_get_window_type(active) == GDK_WINDOW_FOREIGN;
    g_clear_object(&active);
    return !other;
}
#endif

/* (GTK takes it from its own translation to the language of the desktop) */
BOOL _crb_app_is_right_to_left(void) {
    return gtk_widget_get_default_direction() == GTK_TEXT_DIR_RTL;
}

BOOL _crb_app_is_active(void) {
    GList *toplevels = gtk_window_list_toplevels();
    BOOL active = NO;
    for (GList *l = toplevels; l && !active; l = l->next) {
        if (!GTK_IS_WINDOW(l->data) || !gtk_window_is_active(GTK_WINDOW(l->data))) continue;
#if CR_GTK == 3
        /* the window of the list of a pop-up button is kept when it closes, and on Wayland it is not told that it has
           lost the focus (an open one: below) */
        if (!gtk_widget_get_mapped(l->data) || gtk_window_get_window_type(GTK_WINDOW(l->data)) == GTK_WINDOW_POPUP) continue;
        if (_cr_gtk_window_missed_focus_out(l->data)) continue;
#endif
        active = YES;
    }
    g_list_free(toplevels);
#if CR_GTK == 3
    active = active || _cr_menu_has_focus();
#endif
    return active;
}

void _crb_app_run(void) {
    if (!g_mainLoop) {
        g_mainLoop = g_main_loop_new(NULL, FALSE);
    }
    _cr_signals_retain();
    _cr_main_loop_run_pooled(g_mainLoop);
    _cr_signals_release();
}

BOOL _crb_app_is_running(void) {
    return (g_mainLoop && g_main_loop_is_running(g_mainLoop)) ? YES : NO;
}

void _crb_app_stop(void) {
    if (_crb_app_is_running()) g_main_loop_quit(g_mainLoop);
    _cr_quit_nested_loops();
}
