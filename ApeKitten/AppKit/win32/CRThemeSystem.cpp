/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The colours and font of the system (_cr_win32.h): the system colours and the accent colour of the window manager.
 * The system colours have no dark variant: whether programs are to be dark is a setting of its own, and the dark
 * colours are fixed here (those of the dark mode of Windows' own programs).
 */
#ifdef _WIN32

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <dwmapi.h>
#include <string.h>

#include "_cr_win32.h"

namespace {

void set_rgb(double out[3], unsigned rgb) {
    out[0] = ((rgb >> 16) & 255) / 255.0;
    out[1] = ((rgb >> 8) & 255) / 255.0;
    out[2] = (rgb & 255) / 255.0;
}

unsigned long color_of_the_system(int index) {
    return GetSysColor(index);
}

void system_color(double out[3], int index) {
    COLORREF c = _cr_system_color(index);
    set_rgb(out, ((unsigned)GetRValue(c) << 16) | ((unsigned)GetGValue(c) << 8) | GetBValue(c));
}

int high_contrast(void) {
    HIGHCONTRASTW info;
    info.cbSize = sizeof(info);
    return SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(info), &info, 0) && (info.dwFlags & HCF_HIGHCONTRASTON);
}

int apps_use_dark(void) {
    DWORD light = 1, size = sizeof(light);
    if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                     L"AppsUseLightTheme", RRF_RT_REG_DWORD, NULL, &light, &size) != ERROR_SUCCESS) {
        return 0;
    }
    return !light;
}

} // namespace

int (*_cr_system_high_contrast)(void) = high_contrast;
unsigned long (*_cr_system_color)(int index) = color_of_the_system;

extern "C" void _cr_system_theme(_CRSystemTheme *theme, int appearance) {
    memset(theme, 0, sizeof(*theme));
    int contrast = _cr_system_high_contrast();
    theme->contrast = contrast;
    /* a high contrast scheme is what the user chose to see: its colours stand, whatever a program asks for */
    theme->dark = !contrast && (appearance >= 0 ? appearance == 1 : apps_use_dark());
    if (theme->dark) {
        set_rgb(theme->window_bg, 0x202020);
        set_rgb(theme->window_fg, 0xffffff);
        set_rgb(theme->view_bg, 0x2b2b2b);
        set_rgb(theme->view_fg, 0xf0f0f0);
    } else {
        system_color(theme->window_bg, COLOR_BTNFACE);
        system_color(theme->window_fg, COLOR_BTNTEXT);
        system_color(theme->view_bg, COLOR_WINDOW);
        system_color(theme->view_fg, COLOR_WINDOWTEXT);
    }
    system_color(theme->accent_bg, COLOR_HIGHLIGHT);
    system_color(theme->accent_fg, COLOR_HIGHLIGHTTEXT);
    system_color(theme->disabled_fg, COLOR_GRAYTEXT);
    DWORD accent = 0;
    BOOL opaque = FALSE;
    if (!contrast && SUCCEEDED(DwmGetColorizationColor(&accent, &opaque)) && (accent & 0xffffff)) {
        set_rgb(theme->accent_bg, accent & 0xffffff);
        double luma = 0.299 * theme->accent_bg[0] + 0.587 * theme->accent_bg[1] + 0.114 * theme->accent_bg[2];
        set_rgb(theme->accent_fg, luma > 0.65 ? 0x000000 : 0xffffff);
    }
    if (contrast) {
        double luma = 0.299 * theme->window_bg[0] + 0.587 * theme->window_bg[1] + 0.114 * theme->window_bg[2];
        theme->dark = luma < 0.5;
    }
    NONCLIENTMETRICSW metrics;
    metrics.cbSize = sizeof(metrics);
    if (!SystemParametersInfoW(SPI_GETNONCLIENTMETRICS, sizeof(metrics), &metrics, 0)
        || !WideCharToMultiByte(CP_UTF8, 0, metrics.lfMessageFont.lfFaceName, -1, theme->font_family,
                                sizeof(theme->font_family), NULL, NULL)) {
        strcpy(theme->font_family, "Segoe UI");
    }
}

#endif /* _WIN32 */
