/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The theme of the system on Windows (backend/_crb_theme.h), read by CRThemeSystem.cpp */
#ifdef _WIN32

#import "../backend/_crb_theme.h"
#import "../backend/_crb_image.h"
#import "_cr_win32.h"
#import <pthread.h>

/* Threads which draw pictures read the theme too: loading it is behind the lock */
static pthread_mutex_t g_themeLock = PTHREAD_MUTEX_INITIALIZER;
static BOOL g_themeLoaded = NO;
static CRTheme g_theme;
static BOOL g_darkControls = NO;
static NSString *g_themeFontFamily = nil;
static int g_appearanceOverride = -1; /* NSApp.appearance: -1 the system's, 0 light, 1 dark */

static CRThemeRGB _cr_rgb(const double v[3]) {
    CRThemeRGB c = { v[0], v[1], v[2] };
    return c;
}

static void _cr_load_theme_locked(void) {
    if (g_themeLoaded) return;
    _CRSystemTheme t;
    _cr_system_theme(&t, g_appearanceOverride);
    g_theme.windowBackground = _cr_rgb(t.window_bg);
    g_theme.windowForeground = _cr_rgb(t.window_fg);
    g_theme.viewBackground = _cr_rgb(t.view_bg);
    g_theme.viewForeground = _cr_rgb(t.view_fg);
    g_theme.accentBackground = _cr_rgb(t.accent_bg);
    g_theme.accentForeground = _cr_rgb(t.accent_fg);
    g_theme.dark = t.dark != 0;
    g_theme.hasContrast = t.contrast != 0;
    if (g_theme.hasContrast) {
        /* (the pairs of WinUI's menus and text fields in a contrast theme) */
        g_theme.contrast = (CRThemeContrast){
            .background = _cr_rgb(t.view_bg),       /* COLOR_WINDOW */
            .text = _cr_rgb(t.window_fg),           /* COLOR_BTNTEXT */
            .detail = _cr_rgb(t.view_fg),           /* COLOR_WINDOWTEXT */
            .disabled = _cr_rgb(t.disabled_fg),     /* COLOR_GRAYTEXT */
            .border = _cr_rgb(t.view_fg),
            .highlight = _cr_rgb(t.accent_bg),      /* COLOR_HIGHLIGHT */
            .highlightText = _cr_rgb(t.accent_fg),  /* COLOR_HIGHLIGHTTEXT */
            .fieldBackground = _cr_rgb(t.window_bg), /* COLOR_BTNFACE */
            .fieldText = _cr_rgb(t.window_fg),
        };
    }
    g_darkControls = t.dark && !t.contrast;
    g_themeFontFamily = [NSString stringWithUTF8String:t.font_family];
    g_themeLoaded = YES;
}

const CRTheme *_crb_theme(void) {
    pthread_mutex_lock(&g_themeLock);
    _cr_load_theme_locked();
    pthread_mutex_unlock(&g_themeLock);
    return &g_theme;
}

int _cr_win32_dark_controls(void) {
    (void)_crb_theme(); /* (loads it) */
    return g_darkControls;
}

NSString *_crb_system_font_family(void) {
    pthread_mutex_lock(&g_themeLock);
    _cr_load_theme_locked();
    NSString *family = g_themeFontFamily;
    pthread_mutex_unlock(&g_themeLock);
    return family ?: @"Segoe UI";
}

void _CRWin32ThemeChanged(void) {
    pthread_mutex_lock(&g_themeLock);
    g_themeLoaded = NO;
    _cr_load_theme_locked();
    pthread_mutex_unlock(&g_themeLock);
    _CRColorsRefresh();
    _CRRetintTemplateImages();
    _cr_win32_windows_theme_changed();
    [[NSNotificationCenter defaultCenter] postNotificationName:@"NSSystemColorsDidChangeNotification" object:nil];
}

void _crb_set_appearance(int dark) {
    if (g_appearanceOverride == dark) return;
    g_appearanceOverride = dark;
    _CRWin32ThemeChanged();
}

#endif /* _WIN32 */
