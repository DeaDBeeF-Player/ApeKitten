/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#define _GNU_SOURCE /* (nftw) */
#import <Foundation/Foundation.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRAnimation.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#include <ftw.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

/* The scratch folder (test_harness.h) */
static char g_scratch[1024];
static int g_scratch_is_ours;

static int remove_entry(const char *path, const struct stat *info, int type, struct FTW *where) {
    (void)info; (void)type; (void)where;
    return remove(path);
}

static void remove_scratch(void) {
    if (g_scratch_is_ours) nftw(g_scratch, remove_entry, 16, FTW_DEPTH | FTW_PHYS);
}

const char *cr_test_scratch_dir(void) {
    if (g_scratch[0]) return g_scratch;
    const char *given = getenv("CR_TEST_FILES");
    if (given && *given) {
        snprintf(g_scratch, sizeof(g_scratch), "%s", given);
        return g_scratch;
    }
    const char *tmp = getenv("TMPDIR");
    snprintf(g_scratch, sizeof(g_scratch), "%s/apekitten-tests-XXXXXX", tmp && *tmp ? tmp : "/tmp");
    if (!mkdtemp(g_scratch)) {
        fprintf(stderr, "cannot make the scratch folder %s\n", g_scratch);
        exit(2);
    }
    g_scratch_is_ours = 1;
    atexit(remove_scratch);
    return g_scratch;
}

int g_tests_run = 0;
int g_tests_failed = 0;
int g_current_test_failed = 0;
int g_tests_skipped = 0;
int g_current_test_skipped = 0;
int g_tests_expected_failed = 0;
int g_tests_unexpected_passed = 0;
int g_tests_leaked_windows = 0;

/* How long every test took is added to the file CR_TEST_TIMES, to find the slow ones: "suite test milliseconds busy", busy
   being the time this process was working, so that a wait can be told from work. Several processes can share the file. */
static const char *g_suite_name = "";

static double clock_ms(clockid_t clock) {
    struct timespec now;
    clock_gettime(clock, &now);
    return (double)now.tv_sec * 1000 + (double)now.tv_nsec / 1000000;
}

void cr_test_mark(const char *name, int running) {
    static double wall, busy;
    if (running) {
        wall = clock_ms(CLOCK_MONOTONIC);
        busy = clock_ms(CLOCK_PROCESS_CPUTIME_ID);
        return;
    }
    const char *path = getenv("CR_TEST_TIMES");
    FILE *file = path && *path ? fopen(path, "a") : NULL;
    if (!file) return;
    fprintf(file, "%s %s %.0f %.0f\n", g_suite_name, name, clock_ms(CLOCK_MONOTONIC) - wall,
            clock_ms(CLOCK_PROCESS_CPUTIME_ID) - busy);
    fclose(file);
}

#if !CR_TEST_APPKIT
int cr_test_hide_leftover_windows(char *report, size_t size) {
    (void)report; (void)size;
    return 0;
}
#endif

/* The expectation list (GTK3 only): one test per line, "name  reason", '#' starts a comment. A listed test
   which fails is an expected failure; one which passes is reported and counted as a failure, so the list cannot go
   stale. The Makefile defines CR_TEST_EXPECTED_FAILURES (the path, relative to the directory `make` runs in) on GTK3
   and not on GTK4. */
#define MAX_EXPECTED 128
static struct {
    char name[96];
    int used;
} g_expected[MAX_EXPECTED];
static int g_expected_count = 0;
static int g_expected_loaded = 0;

int cr_test_expects_failure(const char *name) {
    for (int i = 0; i < g_expected_count; i++) {
        if (strcmp(g_expected[i].name, name) == 0) {
            g_expected[i].used = 1;
            return 1;
        }
    }
    return 0;
}

#ifdef CR_TEST_EXPECTED_FAILURES
/* Returns 0, or the number of the malformed or unreadable part (a message is printed) */
static int load_expected_failures(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) {
        fprintf(stderr, "cannot read the expected failure list '%s': run the tests from the ApeKitten directory\n", path);
        return 1;
    }
    char line[512];
    int lineNo = 0, errors = 0;
    while (fgets(line, sizeof(line), f)) {
        lineNo++;
        char name[96], reason[2]; /* (of the reason only that there is one matters) */
        const char *p = line;
        while (*p == ' ' || *p == '\t') {
            p++;
        }
        if (*p == '#' || *p == '\n' || *p == 0) {
            continue;
        }
        if (sscanf(p, "%95s %1s", name, reason) != 2 || strncmp(name, "test_", 5) != 0) {
            fprintf(stderr, "%s:%d: expected 'test_name reason'\n", path, lineNo);
            errors++;
            continue;
        }
        if (cr_test_expects_failure(name) || g_expected_count == MAX_EXPECTED) {
            fprintf(stderr, "%s:%d: duplicate entry or too many entries: %s\n", path, lineNo, name);
            errors++;
            continue;
        }
        strcpy(g_expected[g_expected_count].name, name);
        g_expected[g_expected_count].used = 0;
        g_expected_count++;
    }
    fclose(f);
    g_expected_loaded = 1;
    return errors;
}
#endif

extern void run_runtime_tests(void);
extern void run_runtime_thread_tests(void);
extern void run_ref_table_tests(void);
extern void run_arc_tests(void);
extern void run_msgsendsuper_tests(void);
extern void run_dispatch_tests(void);
extern void run_foundation_tests(void);
extern void run_foundation_copy_tests(void);
extern void run_foundation_types_tests(void);
extern void run_url_session_tests(void);
extern void run_metal_tests(void);
extern void run_menu_title_tests(void);
extern void run_menu_shortcuts_tests(void);
extern void run_menu_literal_tests(void);
extern void run_modernmenu_tests(void);
extern void run_menus_toolbars_tests(void);
extern void run_search_index_tests(void);
extern void run_modern_search_tests(void);
extern void run_toolbarmetrics_tests(void);
extern void run_control_geometry_tests(void);
extern void run_button_types_tests(void);
extern void run_edit_action_tests(void);
extern void run_undo_tests(void);
extern void run_localization_tests(void);
extern void run_dealloc_order_tests(void);
extern void run_sigterm_tests(void);
extern void run_locale_tests(void);
extern int run_locale_scenario(const char *name);
extern void run_current_event_tests(void);
extern void run_cursor_tests(void);
extern void run_gtk4_menu_tests(void);
extern void run_gtk4_drop_tests(void);
extern void run_other_events_tests(void);
extern void run_key_events_tests(void);
extern void run_outbound_drag_tests(void);
extern void run_workspace_tests(void);
extern void run_recycle_tests(void);
extern void run_about_rtf_tests(void);
#if CR_GTK == 4
extern int run_gtk4_startup_scenario(void);
#endif
extern void run_table_header_tests(void);
extern void run_field_selection_tests(void);
extern void run_api_gaps_tests(void);
extern void run_table_dnd_tests(void);
extern void run_table_keys_tests(void);
extern void run_layout_fixes_tests(void);
extern void run_view_order_tests(void);
extern void run_stack_layout_tests(void);
extern void run_table_layout_tests(void);
extern void run_outline_view_tests(void);
extern void run_paint_clip_tests(void);
extern void run_selection_shape_tests(void);
extern void run_context_menu_outline_tests(void);
extern void run_view_layout_tests(void);
extern void run_progress_tests(void);
extern void run_scroll_notifications_tests(void);
extern void run_occlusion_tests(void);
extern void run_app_modal_tests(void);
extern void run_click_focus_tests(void);
extern void run_focus_chain_tests(void);
extern void run_initial_focus_tests(void);
extern void run_toolbar_toggle_tests(void);
extern void run_toolbar_select_tests(void);
extern void run_escape_key_tests(void);
extern void run_cell_keys_tests(void);
extern void run_field_editing_tests(void);
extern void run_text_signatures_tests(void);
extern void run_copying_tests(void);
extern void run_panels_tests(void);
extern void run_save_panel_tests(void);
extern void run_color_panel_tests(void);
extern void run_modern_layout_tests(void);
extern void run_modern_behaviour_tests(void);
extern void run_menu_access_keys_tests(void);
extern void run_menu_alternates_tests(void);
extern void run_animation_tests(void);
extern void run_selection_loop_tests(void);
extern void run_styling_tests(void);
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
extern void run_textutf16_tests(void);
extern void run_pasteboard_tests(void);
extern void run_popover_fit_tests(void);
extern void run_modern_popup_tests(void);
extern void run_modern_open_tests(void);
extern void run_menu_bar_visible_tests(void);
extern void run_modern_animation_tests(void);
extern void run_modern_field_tests(void);
extern void run_modern_result_tests(void);
extern void run_modern_direction_tests(void);
extern void run_modern_reader_tests(void);
extern void run_modern_context_tests(void);
extern void run_menu_key_tests(void);
extern void run_modern_item_views_tests(void);
#if CR_GTK == 3
extern int run_styling_scenario(const char *name);
#endif
extern int run_program_icon_scenario(void);
extern void run_hidpi_tests(void);
extern int run_hidpi_scenario(void);
extern int run_sigterm_scenario(const char *name);
extern int run_defaults_scenario(const char *number);
extern void run_image_drawing_tests(void);
extern void run_affine_transform_tests(void);
extern void run_bitmap_context_tests(void);
extern void run_pdf_tests(void);
extern void run_utf_tests(void);
extern void run_string16_tests(void);
extern void run_utftext_tests(void);
extern void run_stringunicode_tests(void);
extern void run_attrstring_tests(void);
extern void run_pdfcg_tests(void);
extern void run_pdfstroke_tests(void);
extern void run_nsimagepdf_tests(void);
extern void run_blocks_tests(void);
extern void run_blocksui_tests(void);

/* The widget tests (test_appkit.m) are built only when the Makefile defines CR_TEST_APPKIT (GTK4 for now) */
#if CR_TEST_APPKIT
extern void run_appkit_tests(void);
extern int run_last_window_quits_scenario(void);
extern int run_sigterm_in_menu_scenario(void);
extern int run_sigterm_in_popover_scenario(void);
#endif

typedef struct {
    const char *name;
    int core; /* backend independent: runs on every GTK backend, selected by --suite=core */
    void (*run)(void);
} TestSuite;

static const TestSuite g_suites[] = {
    { "runtime", 1, run_runtime_tests },
    { "runtimethreads", 1, run_runtime_thread_tests },
    { "reftable", 1, run_ref_table_tests },
    { "arc", 1, run_arc_tests },
    { "msgsendsuper", 1, run_msgsendsuper_tests },
    { "dispatch", 1, run_dispatch_tests },
    { "foundation", 1, run_foundation_tests },
    { "foundationcopy", 1, run_foundation_copy_tests },
    { "foundationtypes", 1, run_foundation_types_tests },
    { "urlsession", 1, run_url_session_tests },
#if CR_TEST_APPKIT
    { "appkit", 0, run_appkit_tests },
#endif
    { "image", 1, run_image_drawing_tests },
    { "affine", 1, run_affine_transform_tests },
    { "bitmap", 1, run_bitmap_context_tests },
    { "menus", 0, run_menu_title_tests },
    { "menushortcuts", 0, run_menu_shortcuts_tests },
    { "menuliteral", 0, run_menu_literal_tests },
    { "modernmenu", 0, run_modernmenu_tests },
    { "menustoolbars", 0, run_menus_toolbars_tests },
    { "searchindex", 0, run_search_index_tests },
    { "modernsearch", 0, run_modern_search_tests },
    { "edit", 0, run_edit_action_tests },
    { "undo", 0, run_undo_tests },
    { "localization", 0, run_localization_tests },
    { "dealloc", 0, run_dealloc_order_tests },
    { "sigterm", 0, run_sigterm_tests },
    { "locale", 0, run_locale_tests },
    { "currentevent", 0, run_current_event_tests },
    { "cursors", 0, run_cursor_tests },
    { "gtk4menu", 0, run_gtk4_menu_tests },
    { "gtk4drop", 0, run_gtk4_drop_tests },
    { "otherevents", 0, run_other_events_tests },
    { "keyevents", 0, run_key_events_tests },
    { "outbounddrag", 0, run_outbound_drag_tests },
    { "workspace", 0, run_workspace_tests },
    { "recycle", 0, run_recycle_tests },
    { "aboutrtf", 1, run_about_rtf_tests },
    { "tableheader", 0, run_table_header_tests },
    { "fieldselection", 0, run_field_selection_tests },
    { "apigaps", 0, run_api_gaps_tests },
    { "tablednd", 0, run_table_dnd_tests },
    { "tablekeys", 0, run_table_keys_tests },
    { "layoutfixes", 0, run_layout_fixes_tests },
    { "vieworder", 0, run_view_order_tests },
    { "stacklayout", 0, run_stack_layout_tests },
    { "tablelayout", 0, run_table_layout_tests },
    { "outlineview", 0, run_outline_view_tests },
    { "paintclip", 0, run_paint_clip_tests },
    { "selectionshape", 0, run_selection_shape_tests },
    { "contextmenuoutline", 0, run_context_menu_outline_tests },
    { "viewlayout", 0, run_view_layout_tests },
    { "progress", 0, run_progress_tests },
    { "scrollnotify", 0, run_scroll_notifications_tests },
    { "occlusion", 0, run_occlusion_tests },
    { "appmodal", 0, run_app_modal_tests },
    { "clickfocus", 0, run_click_focus_tests },
    { "focuschain", 0, run_focus_chain_tests },
    { "initialfocus", 0, run_initial_focus_tests },
    { "toolbartoggle", 0, run_toolbar_toggle_tests },
    { "toolbarselect", 0, run_toolbar_select_tests },
    { "toolbarmetrics", 0, run_toolbarmetrics_tests },
    { "controlgeometry", 0, run_control_geometry_tests },
    { "buttontypes", 0, run_button_types_tests },
    { "escapekey", 0, run_escape_key_tests },
    { "cellkeys", 0, run_cell_keys_tests },
    { "fieldediting", 0, run_field_editing_tests },
    { "textsignatures", 0, run_text_signatures_tests },
    { "copying", 0, run_copying_tests },
    { "panels", 0, run_panels_tests },
    { "savepanel", 0, run_save_panel_tests },
    { "colorpanel", 0, run_color_panel_tests },
    { "modernlayout", 0, run_modern_layout_tests },
    { "modernbehaviour", 0, run_modern_behaviour_tests },
    { "menuaccesskeys", 0, run_menu_access_keys_tests },
    { "menualternates", 0, run_menu_alternates_tests },
    { "animation", 0, run_animation_tests },
    { "selectionloop", 0,run_selection_loop_tests },
    { "styling", 0, run_styling_tests },
    { "tableattributed", 0, run_table_attributed_tests },
    { "dragimage", 0, run_drag_image_tests },
    { "tabstext", 0, run_tabs_text_tests },
    { "tabsfit", 0, run_tabsfit_tests },
    { "text_smoothing", 0, run_text_smoothing_tests },
    { "text_runs", 0, run_text_runs_tests },
    { "textlayout", 0, run_textlayout_tests },
    { "labelruns", 0, run_labelruns_tests },
    { "expansiontip", 0, run_expansiontip_tests },
    { "truncation", 0, run_truncation_tests },
    { "fonttraits", 0, run_fonttraits_tests },
    { "textutf16", 0, run_textutf16_tests },
    { "pasteboard", 0, run_pasteboard_tests },
    { "popoverfit", 0, run_popover_fit_tests },
    { "modernpopup", 0, run_modern_popup_tests },
    { "modernopen", 0, run_modern_open_tests },
    { "menubarvisible", 0, run_menu_bar_visible_tests },
    { "modernanimation", 0, run_modern_animation_tests },
    { "modernfield", 0, run_modern_field_tests },
    { "modernresult", 0, run_modern_result_tests },
    { "moderndirection", 0, run_modern_direction_tests },
    { "modernreader", 0, run_modern_reader_tests },
    { "moderncontext", 0, run_modern_context_tests },
    { "menukey", 0, run_menu_key_tests },
    { "modernitemviews", 0, run_modern_item_views_tests },
    { "hidpi", 0, run_hidpi_tests },
    { "pdf", 1, run_pdf_tests },
    { "utf", 1, run_utf_tests },
    { "string16", 1, run_string16_tests },
    { "utftext", 1, run_utftext_tests },
    { "stringunicode", 1, run_stringunicode_tests },
    { "attrstring", 1, run_attrstring_tests },
    { "pdfcg", 1, run_pdfcg_tests },
    { "pdfstroke", 1, run_pdfstroke_tests },
    { "nsimagepdf", 0, run_nsimagepdf_tests },
    { "blocks", 1, run_blocks_tests },
    { "blocksui", 0, run_blocksui_tests },
    { "metal", 1, run_metal_tests },
};
#define SUITE_COUNT (sizeof(g_suites) / sizeof(g_suites[0]))

/* The names --suite= takes: every suite of this build, and "core" */
static void print_suite_names(FILE *out) {
    fprintf(out, "suites: core");
    for (size_t i = 0; i < SUITE_COUNT; i++) fprintf(out, " %s", g_suites[i].name);
    fprintf(out, "\n");
}

/* Is suite `s` selected by the list "a,b,core"? A NULL list selects every suite. */
static int suite_selected(const TestSuite *s, const char *list) {
    if (!list) {
        return 1;
    }
    size_t nameLen = strlen(s->name);
    for (const char *p = list; *p;) {
        const char *end = strchr(p, ',');
        size_t len = end ? (size_t)(end - p) : strlen(p);
        if ((len == nameLen && strncmp(p, s->name, len) == 0) || (len == 4 && strncmp(p, "core", 4) == 0 && s->core)) {
            return 1;
        }
        p += len + (end ? 1 : 0);
    }
    return 0;
}

const char *g_tests_only = NULL; /* --only=a,b, see test_harness.h */

static int g_suite_finished = 0;

/* Code under test can call exit(), for example -terminate: without a run loop: that must not pass for success. */
static void fail_if_ended_early(void) {
    if (!g_suite_finished) {
        fprintf(stderr, "\nFAIL: the test program exited before all tests had run (%d started, %d failed)\n",
                g_tests_run, g_tests_failed);
        fflush(NULL);
        _exit(1);
    }
}

int main(int argc, const char *argv[]) {
    /* the results go to stdout and stderr: whole lines, also in a file or a pipe */
    setvbuf(stdout, NULL, _IOLBF, BUFSIZ);
#if !defined(_WIN32) && CR_GTK == 4
    /* No test uses the accessibility bus. GTK would look for it in every process and complain that there is none where
       there is no desktop session; this is the setting it recommends then. One which the caller gave is kept. */
    setenv("GTK_A11Y", "none", 0);
#endif
    _CRModernMenuSetDefaultForTests(NO);
    /* tests/test_foundation.m: one of several processes which save user defaults */
    if (argc > 1 && strncmp(argv[1], "--defaults-scenario=", 20) == 0) {
        @autoreleasepool {
            return run_defaults_scenario(argv[1] + 20);
        }
    }
    /* the cases of tests/test_sigterm.m, each in a process of its own */
    if (argc > 1 && strncmp(argv[1], "--sigterm-scenario=", 19) == 0) {
        @autoreleasepool {
            return run_sigterm_scenario(argv[1] + 19);
        }
    }
    /* the cases of tests/test_locale.m, each in a process of its own */
    if (argc > 1 && strncmp(argv[1], "--locale-scenario=", 18) == 0) {
        @autoreleasepool {
            return run_locale_scenario(argv[1] + 18);
        }
    }
    /* tests/test_hidpi.m: a window under GDK_SCALE, in a process of its own */
    if (argc > 1 && strcmp(argv[1], "--hidpi-scenario") == 0) {
        @autoreleasepool {
            return run_hidpi_scenario();
        }
    }
    /* tests/test_styling.m: a copy of this program which looks for its icon */
    if (argc > 1 && strcmp(argv[1], "--program-icon-scenario") == 0) {
        @autoreleasepool {
            return run_program_icon_scenario();
        }
    }
#if CR_GTK == 3
    /* tests/test_styling.m: the desktop's dark preference and accent colour, in a process of its own */
    if (argc > 1 && strncmp(argv[1], "--styling-scenario=", 19) == 0) {
        @autoreleasepool {
            return run_styling_scenario(argv[1] + 19);
        }
    }
#endif
#if CR_GTK == 4
    /* tests/test_gtk4_menu.m: the start of a GTK 4 process, with the log counted */
    if (argc > 1 && strcmp(argv[1], "--gtk4-startup") == 0) {
        @autoreleasepool {
            return run_gtk4_startup_scenario();
        }
    }
#endif
#if CR_TEST_APPKIT
    /* a test which needs a process of its own runs this program again */
    if (argc > 1 && strcmp(argv[1], "--last-window-quits") == 0) {
        @autoreleasepool {
            return run_last_window_quits_scenario();
        }
    }
    if (argc > 1 && strcmp(argv[1], "--sigterm-in-menu") == 0) {
        @autoreleasepool {
            return run_sigterm_in_menu_scenario();
        }
    }
    if (argc > 1 && strcmp(argv[1], "--sigterm-in-popover") == 0) {
        @autoreleasepool {
            return run_sigterm_in_popover_scenario();
        }
    }
#endif

    _CRAnimationsSetWanted(0); /* the menus are open and closed at once; tests/test_modern_animation.m has its own clock */

    /* --suite=a,b (the names of g_suites; "core" = the backend independent ones) */
    const char *suites = NULL;
    int list = 0;
    for (int i = 1; i < argc; i++) {
        if (strncmp(argv[i], "--suite=", 8) == 0) {
            suites = argv[i] + 8;
        } else if (strncmp(argv[i], "--only=", 7) == 0) {
            g_tests_only = argv[i] + 7;
        } else if (strcmp(argv[i], "--list-suites") == 0) { /* those --suite= selects, for scripts/test-parallel.sh */
            list = 1;
        } else {
            fprintf(stderr, "usage: %s [--suite=name,...] [--only=substring,...] | --list-suites\n", argv[0]);
            print_suite_names(stderr);
            return 2;
        }
    }
    int selected = 0;
    for (size_t i = 0; i < SUITE_COUNT; i++) {
        selected += suite_selected(&g_suites[i], suites);
    }
    if (selected == 0) {
        fprintf(stderr, "no test suite matches '%s' in this build\n", suites);
        print_suite_names(stderr);
        return 2;
    }
    if (list) {
        for (size_t i = 0; i < SUITE_COUNT; i++) {
            if (suite_selected(&g_suites[i], suites)) printf("%s\n", g_suites[i].name);
        }
        return 0;
    }
    atexit(fail_if_ended_early);
    /* user defaults are saved by themselves: those of the tests go with the scratch folder, and none are found */
    char config[1100];
    snprintf(config, sizeof(config), "%s/config", cr_test_scratch_dir());
    setenv("XDG_CONFIG_HOME", config, 1);

#ifdef CR_TEST_EXPECTED_FAILURES
    if (load_expected_failures(CR_TEST_EXPECTED_FAILURES) != 0) {
        return 2;
    }
#endif

    int appkitRan = 0;
    @autoreleasepool {
        for (size_t i = 0; i < SUITE_COUNT; i++) {
            if (suite_selected(&g_suites[i], suites)) {
                g_suite_name = g_suites[i].name;
                g_suites[i].run();
                cr_test_check_leftover_windows(g_suites[i].name);
                appkitRan |= strcmp(g_suites[i].name, "appkit") == 0;
            }
        }
    }

    /* an entry which names no test of the suite which has run is a typo or a left-over */
    int staleEntries = 0;
    if (appkitRan && !g_tests_only) {
        for (int i = 0; i < g_expected_count; i++) {
            if (!g_expected[i].used) {
                fprintf(stderr, "[STALE] %s is in the expected failure list but no such test ran\n", g_expected[i].name);
                staleEntries++;
            }
        }
    }

    g_suite_finished = 1;
    int failed = g_tests_failed + staleEntries;
    printf("\nSummary: %d/%d tests passed%s\n", g_tests_run - g_tests_failed - g_tests_expected_failed, g_tests_run,
           g_tests_only ? " (scoped by --only: a partial run)" : "");
    if (g_tests_only && g_tests_run == 0 && g_tests_skipped == 0) {
        fprintf(stderr, "no test name contains any of '%s'\n", g_tests_only);
        return 2;
    }
    if (g_expected_loaded) {
        printf("Passed: %d, failed: %d, expected failures: %d, skipped: %d\n",
               g_tests_run - g_tests_failed - g_tests_expected_failed, g_tests_failed + staleEntries,
               g_tests_expected_failed, g_tests_skipped);
        if (g_tests_unexpected_passed > 0) {
            printf("Unexpected passes (counted as failed): %d\n", g_tests_unexpected_passed);
        }
        if (staleEntries > 0) {
            printf("Stale list entries (counted as failed): %d\n", staleEntries);
        }
    }
    if (g_tests_leaked_windows > 0) {
        printf("Windows left visible by suites (counted as failures): %d\n", g_tests_leaked_windows);
    }
    if (g_tests_skipped > 0) {
        printf("Skipped on this backend: %d\n", g_tests_skipped);
    }
    return failed == 0 ? 0 : 1;
}
