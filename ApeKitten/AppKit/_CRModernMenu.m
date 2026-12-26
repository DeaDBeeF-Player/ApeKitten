/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The modern menus: whether a program has them, and in which style (CRModernMenu.h, _CRModernMenu.h).
 */
#import "_CRModernMenu.h"
#include <stdlib.h>
#include <string.h>

static BOOL g_enabled = NO;          /* what the program has set */
static BOOL g_transparency = YES;
static BOOL g_decided = NO;          /* the first menu was built: the two below hold */
static BOOL g_decidedEnabled = NO;
static BOOL g_decidedInUse = NO;
static int g_availableForTests = -1;

/* The value of an environment variable: 1, 0, or -1 when it is not set or something else */
static int _cr_env_switch(const char *name) {
    const char *value = getenv(name);
    if (!value) return -1;
    if (strcmp(value, "1") == 0) return 1;
    if (strcmp(value, "0") == 0) return 0;
    return -1;
}

/* Can the backend show modern menus? */
static BOOL _cr_backend_has_modern_menus(void) {
    if (g_availableForTests >= 0) return g_availableForTests == 1;
    /* APEKITTEN STUB: no backend has the window for a modern menu yet. The answer of the backend belongs here, and only
       here: return _crb_popup_available(); */
    return NO;
}

void CRSetModernMenusEnabled(BOOL enabled) {
    g_enabled = enabled;
}

BOOL CRModernMenusEnabled(void) {
    if (g_decided) return g_decidedEnabled;
    int env = _cr_env_switch("APEKITTEN_MODERN_MENU");
    return env >= 0 ? env == 1 : g_enabled;
}

BOOL CRModernMenusInUse(void) {
    if (g_decided) return g_decidedInUse;
    return CRModernMenusEnabled() && _cr_backend_has_modern_menus();
}

void CRSetModernMenuTransparencyEnabled(BOOL enabled) {
    g_transparency = enabled;
}

BOOL CRModernMenuTransparencyEnabled(void) {
    int env = _cr_env_switch("APEKITTEN_MODERN_MENU_TRANSPARENCY");
    return env >= 0 ? env == 1 : g_transparency;
}

BOOL _CRModernMenusInUse(void) {
    if (!g_decided) {
        g_decidedEnabled = CRModernMenusEnabled();
        g_decidedInUse = CRModernMenusInUse();
        g_decided = YES;
    }
    return g_decidedInUse;
}

void _CRModernMenuResetForTests(int available) {
    g_enabled = NO;
    g_transparency = YES;
    g_decided = NO;
    g_decidedEnabled = NO;
    g_decidedInUse = NO;
    g_availableForTests = available;
}
