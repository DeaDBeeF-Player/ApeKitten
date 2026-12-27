/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The theme of the desktop through GTK (_crb_theme.h): its colours and font, dark or light, and their changes */
#import <AppKit/AppKit.h>
#import "../backend/_crb_theme.h"
#import "../_CRDrawing.h"
#import "_cr_gtk.h"
#import <math.h>
#import <pango/pango.h>
#import <pthread.h>
#import <stdlib.h>

/* Only the main thread loads the theme (it asks GTK); the others, which draw pictures, read what it has, the values
   here until then */
static BOOL g_themeLoaded = NO;
static CRTheme g_theme = {
    .windowBackground = { 0.95, 0.95, 0.95 },
    .windowForeground = { 0.12, 0.12, 0.12 },
    .viewBackground = { 1.0, 1.0, 1.0 },
    .viewForeground = { 0.12, 0.12, 0.12 },
    .accentBackground = { 0.21, 0.52, 0.89 },
    .accentForeground = { 1.0, 1.0, 1.0 },
};
static NSString *g_themeFontFamily = nil;
static pthread_mutex_t g_fontFamilyLock = PTHREAD_MUTEX_INITIALIZER;

static void _cr_set_font_family(NSString *family) {
    pthread_mutex_lock(&g_fontFamilyLock);
    g_themeFontFamily = family;
    pthread_mutex_unlock(&g_fontFamilyLock);
}

/* GtkStyleContext is deprecated since GTK 4.10 without a replacement for reading a named colour of the theme */
static BOOL _cr_lookup_color(GtkStyleContext *sc, const char *name, CRThemeRGB *out) {
    GdkRGBA c;
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    gboolean found = gtk_style_context_lookup_color(sc, name, &c);
    G_GNUC_END_IGNORE_DEPRECATIONS
    if (!found) return NO;
    out->r = c.red; out->g = c.green; out->b = c.blue;
    return YES;
}

static void _cr_lookup_first(GtkStyleContext *sc, const char *a, const char *b, CRThemeRGB fallback, CRThemeRGB *out) {
    if (_cr_lookup_color(sc, a, out)) return;
    if (b && _cr_lookup_color(sc, b, out)) return;
    *out = fallback;
}

extern void _CRRetintTemplateImages(void);
extern void _cr_text_views_theme_changed(void); /* CRTextView.m */

static void _cr_load_theme(void);

/* Applies a theme change: the colours are looked up again (the semantic NSColors are long-lived objects that
   change in place, so colours a program keeps keep following the theme), template pictures are repainted, the
   program is told with NSSystemColorsDidChangeNotification, and everything is redrawn */
/* GTK 4 keeps the drawing of every widget until that widget itself is invalidated: asking the window to redraw
   leaves its children as they were (they then change when the window is activated). Invalidate all of them. */
static void _cr_queue_draw_tree_child(GtkWidget *c, gpointer data);

static void _cr_queue_draw_tree(GtkWidget *w) {
    gtk_widget_queue_draw(w);
    _cr_gtk_foreach_child(w, _cr_queue_draw_tree_child, NULL);
}

static void _cr_queue_draw_tree_child(GtkWidget *c, gpointer data) {
    (void)data;
    _cr_queue_draw_tree(c);
}

/* Windows carry the style class "cr-dark" in a dark theme, for style rules that differ there */
void _CRApplyThemeClass(GtkWidget *window) {
    _cr_load_theme();
    if (g_theme.dark) _cr_gtk_add_class(window, "cr-dark");
    else _cr_gtk_remove_class(window, "cr-dark");
}

static gboolean _cr_theme_apply(gpointer data) {
    (void)data;
    g_themeLoaded = NO;
    _cr_load_theme();
    _CRColorsRefresh();
    _CRRetintTemplateImages();
    _cr_text_views_theme_changed();
    [[NSNotificationCenter defaultCenter] postNotificationName:@"NSSystemColorsDidChangeNotification" object:nil];
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l; l = l->next) {
        GtkWidget *w = GTK_WIDGET(l->data);
        _CRApplyThemeClass(w);
        _cr_queue_draw_tree(w);
    }
    _cr_gtk_toplevels_free(tops);
    return G_SOURCE_REMOVE;
}

/* The first pass, and a second one a little later for the case that GTK was still loading the new style sheets */
static gboolean _cr_theme_apply_once(gpointer pending) {
    *(guint *)pending = 0;
    _cr_theme_apply(NULL);
    g_timeout_add(500, _cr_theme_apply, NULL);
    return G_SOURCE_REMOVE;
}

/* --- Appearance (dark or light) and the desktop's preferences ---
   GTK 3 knows the theme variant ("gtk-application-prefer-dark-theme", the user's settings.ini) but not the desktop's
   dark preference, which GNOME keeps in GSettings (org.gnome.desktop.interface color-scheme): that is read here and
   turned into the same property. GTK 4 follows the desktop on its own. NSApp.appearance pins the variant for the
   whole program: Aqua light, DarkAqua dark, nil lets the desktop decide again. */

static int g_appearanceOverride = -1; /* NSApp.appearance: -1 the system's, 0 light, 1 dark */
static BOOL g_darkSyncReady = NO;     /* GTK is up and the user's own preference is known */
static BOOL g_userPreferDark = NO;    /* the program's setting before NSApp.appearance or the desktop changed it */
static int g_userColorScheme = 0;     /* GTK 4.20: gtk-interface-color-scheme at the start (0 default, 1 dark, 2 light) */
static BOOL g_settingDark = NO;       /* we are the ones changing the property */

#if CR_GTK == 3
static GSettings *g_ifaceSettings = NULL; /* org.gnome.desktop.interface, NULL when the desktop has no such schema */
static BOOL g_ifaceHasScheme = NO;        /* ... and it has the key "color-scheme" */
#endif

static void _cr_theme_changed(GObject *settings, GParamSpec *pspec, gpointer data);

/* The theme variant the program should have now: the appearance of NSApp, else the user's setting, else the
   desktop's preference */
static void _cr_sync_dark_preference(void) {
    if (!g_darkSyncReady) return;
    GtkSettings *s = gtk_settings_get_default();
    if (!s) return;
    gboolean systemDark = FALSE;
#if CR_GTK == 3
    if (g_ifaceSettings && g_ifaceHasScheme) {
        char *scheme =g_settings_get_string(g_ifaceSettings, "color-scheme");
        systemDark = scheme && strcmp(scheme, "prefer-dark") == 0;
        g_free(scheme);
    }
#endif
    gboolean want = g_appearanceOverride >= 0 ? (g_appearanceOverride == 1) : (g_userPreferDark || systemDark);
    gboolean have = FALSE;
    g_object_get(s, "gtk-application-prefer-dark-theme", &have, NULL);
    g_settingDark = YES;
    if (have != want) g_object_set(s, "gtk-application-prefer-dark-theme", want, NULL);
    GParamSpec *scheme = g_object_class_find_property(G_OBJECT_GET_CLASS(s), "gtk-interface-color-scheme");
    if (scheme && (scheme->flags & G_PARAM_WRITABLE)) {
        /* GTK 4.20 reads the colour scheme before the older property, so a program which pins one has to pin both */
        gint wantScheme = g_appearanceOverride < 0 ? g_userColorScheme : (g_appearanceOverride == 1 ? 2 : 1);
        gint haveScheme = 0;
        g_object_get(s, "gtk-interface-color-scheme", &haveScheme, NULL);
        if (haveScheme != wantScheme) g_object_set(s, "gtk-interface-color-scheme", wantScheme, NULL);
    }
    g_settingDark = NO;
}

static void _cr_prefer_dark_notify(GObject *settings, GParamSpec *pspec, gpointer data) {
    if (!g_settingDark) {
        gboolean have = FALSE;
        g_object_get(settings, "gtk-application-prefer-dark-theme", &have, NULL);
        g_userPreferDark = have;
    }
    _cr_theme_changed(settings, pspec, data);
}

#if CR_GTK == 3
static void _cr_iface_settings_changed(GSettings *settings, const char *key, gpointer data) {
    (void)settings; (void)key; (void)data;
    _cr_sync_dark_preference();
    _cr_theme_changed(NULL, NULL, NULL);
}

static void _cr_iface_settings_init(void) {
    GSettingsSchemaSource *source = g_settings_schema_source_get_default();
    GSettingsSchema *schema = source ? g_settings_schema_source_lookup(source, "org.gnome.desktop.interface", TRUE) : NULL;
    if (!schema) return;
    g_ifaceHasScheme = g_settings_schema_has_key(schema, "color-scheme");
    if (g_ifaceHasScheme || g_settings_schema_has_key(schema, "accent-color")) {
        g_ifaceSettings = g_settings_new_full(schema, NULL, NULL);
        if (g_ifaceHasScheme) g_signal_connect(g_ifaceSettings, "changed::color-scheme", G_CALLBACK(_cr_iface_settings_changed), NULL);
        if (g_settings_schema_has_key(schema, "accent-color")) {
            g_signal_connect(g_ifaceSettings, "changed::accent-color", G_CALLBACK(_cr_iface_settings_changed), NULL);
        }
    }
    g_settings_schema_unref(schema);
}
#endif

/* The accent colours of the desktop (GNOME 47 "accent-color", the colours libadwaita uses) by name; the colour is for
   a selection with white text on it */
typedef struct { const char *name; unsigned rgb; } _CRAccent;
static const _CRAccent kAccentTable[] = {
    { "blue", 0x3584e4 }, { "teal", 0x2190a4 }, { "green", 0x3a944a }, { "yellow", 0xc88800 }, { "orange", 0xed5b00 },
    { "red", 0xe62d42 }, { "pink", 0xd56199 }, { "purple", 0x9141ac }, { "slate", 0x6f8396 },
};

BOOL _CRAccentColorNamed(const char *name, double *r, double *g, double *b) {
    if (!name) return NO;
    for (size_t i = 0; i < sizeof(kAccentTable) / sizeof(kAccentTable[0]); i++) {
        if (strcmp(kAccentTable[i].name, name) != 0) continue;
        if (r) *r = ((kAccentTable[i].rgb >> 16) & 0xff) / 255.0;
        if (g) *g = ((kAccentTable[i].rgb >> 8) & 0xff) / 255.0;
        if (b) *b = (kAccentTable[i].rgb & 0xff) / 255.0;
        return YES;
    }
    return NO;
}

/* The name of the accent colour the desktop has, only when it is not the default blue (a GTK 3 theme has its own
   selection colour, which the default leaves alone). NULL: leave the theme's. The string is valid until the next call. */
#if CR_GTK == 3
static const char *_cr_desktop_accent_name(void) {
    static char *name = NULL;
    g_free(name);
    name = NULL;
    GSettingsSchema *schema = NULL;
    if (!g_ifaceSettings) return NULL;
    g_object_get(g_ifaceSettings, "settings-schema", &schema, NULL);
    if (!schema) return NULL;
    BOOL has = g_settings_schema_has_key(schema, "accent-color");
    g_settings_schema_unref(schema);
    if (!has) return NULL;
    name = g_settings_get_string(g_ifaceSettings, "accent-color");
    if (!name || strcmp(name, "blue") == 0 || !_CRAccentColorNamed(name, NULL, NULL, NULL)) return NULL;
    return name;
}

/* The accent of the desktop as the theme's selection colours (named colours of the application style sheet), so
   that selected rows, check marks and the like have it too. GTK 4 draws its own accent colour and has the libadwaita
   names for it. */
static void _cr_install_desktop_accent(const char *name) {
    static GtkCssProvider *provider = NULL;
    double r, g, b;
    BOOL known = name && _CRAccentColorNamed(name, &r, &g, &b);
    if (!provider) {
        if (!known) return;
        provider = gtk_css_provider_new();
        _cr_gtk_css_load(provider, ""); /* the error counter */
        _cr_gtk_css_install_screen(provider, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION - 2);
    }
    char css[1024] = "";
    if (known) {
        /* The theme's own rules read the colours they define themselves, so the named colours alone change only the
           rules of this library; the common selections of the theme are repeated with the accent (the backdrop
           states, a window which is not the active one, keep the theme's grey) */
        char hex[8];
        snprintf(hex, sizeof hex, "#%02x%02x%02x", (int)(r * 255.0 + 0.5), (int)(g * 255.0 + 0.5), (int)(b * 255.0 + 0.5));
        snprintf(css, sizeof css,
                 "@define-color theme_selected_bg_color %1$s;\n"
                 "@define-color theme_selected_fg_color #ffffff;\n"
                 "list > row:selected:not(:backdrop), .view:selected:not(:backdrop), iconview:selected:not(:backdrop),"
                 " menuitem:hover, modelbutton:hover { background-color: %1$s; color: #ffffff; }\n"
                 "entry selection:not(:backdrop), textview text selection:not(:backdrop),"
                 " label selection:not(:backdrop) { background-color: %1$s; color: #ffffff; }\n"
                 "scale highlight, progressbar progress { background-image: none; background-color: %1$s; }\n",
                 hex);
    }
    gtk_css_provider_load_from_data(provider, css, -1, NULL);
}

/* The width of the border which the theme gives the knob of a slider */
static int _cr_theme_knob_border(void) {
    static const char *const names[] = { "scale", "contents", "trough", "slider" };
    GtkWidgetPath *path = gtk_widget_path_new();
    for (int i = 0; i < 4; i++) {
        gint at = gtk_widget_path_append_type(path, i == 0 ? GTK_TYPE_SCALE : G_TYPE_NONE);
        gtk_widget_path_iter_set_object_name(path, at, names[i]);
        if (i == 0) gtk_widget_path_iter_add_class(path, at, "horizontal");
    }
    GtkStyleContext *style = gtk_style_context_new();
    gtk_style_context_set_path(style, path);
    GtkBorder border;
    gtk_style_context_get_border(style, GTK_STATE_FLAG_NORMAL, &border);
    g_object_unref(style);
    gtk_widget_path_unref(path);
    return border.top;
}

/* The rules for sliders (_cr_install_default_style) count on a border of 1 around the knob, as in Adwaita: with it the knob
   is 2 points larger than what it takes from the track, and those are the thickness of the track. In a theme without that
   border (Yaru) nothing was left, and on a track of no thickness GTK draws neither its filled part nor the focus. The knob
   itself is made larger or smaller by the difference. */
static void _cr_fit_slider_knob(void) {
    static GtkCssProvider *provider = NULL;
    static int fitted = 1;
    if (getenv("APEKITTEN_NO_STYLE")) return;
    int border = MAX(0, MIN(_cr_theme_knob_border(), 4));
    if (border == fitted) return;
    fitted = border;
    if (!provider) {
        provider = gtk_css_provider_new();
        _cr_gtk_css_load(provider, ""); /* the error counter */
        _cr_gtk_css_install_screen(provider, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    }
    char css[256];
    int size = 16 - 2 * border;
    snprintf(css, sizeof css,
             "scale slider { min-width: %1$dpx; min-height: %1$dpx; }\n"
             "scale.cr-slider-14 slider { min-width: %2$dpx; min-height: %2$dpx; }\n"
             "scale.cr-slider-12 slider { min-width: %3$dpx; min-height: %3$dpx; }\n",
             size, size - 2, size - 4);
    gtk_css_provider_load_from_data(provider, css, -1, NULL);
}
#endif

void _crb_set_appearance(int dark) {
    if (g_appearanceOverride == dark) return;
    g_appearanceOverride = dark;
    if (!_cr_gtk_is_initialized()) return; /* applied when GTK is up (_cr_load_theme) */
    _cr_load_theme();
    _cr_sync_dark_preference();
    _cr_theme_apply(NULL);
    _cr_theme_changed(NULL, NULL, NULL); /* again when GTK has loaded the other variant */
}

static void _cr_theme_changed(GObject *settings, GParamSpec *pspec, gpointer data) {
    (void)settings; (void)pspec; (void)data;
    /* GTK reloads the theme's style sheets after the setting changes: look after that */
    static guint pending;
    if (pending) g_source_remove(pending);
    pending = g_timeout_add(120, _cr_theme_apply_once, &pending);
}

#if CR_GTK == 3
/* The theme is GTK's one with a high contrast, light or dark ("HighContrast", "HighContrastInverse"). The desktop's setting
   for it (org.gnome.desktop.a11y.interface high-contrast) comes as the name of the theme too. The variable goes before the
   setting, as in GTK. */
static BOOL _cr_theme_name_has_contrast(void) {
    const char *forced = g_getenv("GTK_THEME");
    char *name = NULL;
    GtkSettings *settings = gtk_settings_get_default();
    if (forced && *forced) name = g_strdup(forced);
    else if (settings) g_object_get(settings, "gtk-theme-name", &name, NULL);
    BOOL contrast = name && g_str_has_prefix(name, "HighContrast");
    g_free(name);
    return contrast;
}

/* WCAG's contrast ratio, from 1 to 21; what isn't text needs 3 to be seen well */
static double _cr_theme_contrast(CRThemeRGB a, CRThemeRGB b) {
    const double parts[2][3] = { { a.r, a.g, a.b }, { b.r, b.g, b.b } }, weights[3] = { 0.2126, 0.7152, 0.0722 };
    double light[2] = { 0.05, 0.05 };
    for (int i = 0; i < 2; i++) {
        for (int k = 0; k < 3; k++) {
            double v = parts[i][k];
            light[i] += weights[k] * (v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4));
        }
    }
    return light[0] > light[1] ? light[0] / light[1] : light[1] / light[0];
}

/* accent: the desktop has an accent colour, which is in the place of the theme's selection (_cr_install_desktop_accent). It is
   not made for a high contrast: then the chosen row has the colours of the text, the other way round. So it has where the
   theme's selection is hardly seen on the background (the dark blue on dark grey of HighContrastInverse), and the borders
   have the colour of the text there. */
static void _cr_take_contrast(CRTheme *theme, GtkStyleContext *sc, BOOL accent) {
    CRThemeContrast *c = &theme->contrast;
    theme->hasContrast = YES;
    _cr_lookup_first(sc, "theme_bg_color", NULL, theme->windowBackground, &c->background);
    _cr_lookup_first(sc, "theme_fg_color", NULL, theme->windowForeground, &c->text);
    c->detail = c->text;
    _cr_lookup_first(sc, "insensitive_fg_color", NULL, c->text, &c->disabled);
    _cr_lookup_first(sc, "borders", NULL, c->text, &c->border);
    if (_cr_theme_contrast(c->border, c->background) < 3) c->border = c->text;
    _cr_lookup_first(sc, "theme_base_color", NULL, c->background, &c->fieldBackground);
    _cr_lookup_first(sc, "theme_text_color", NULL, c->text, &c->fieldText);
    c->highlight = c->text;
    c->highlightText = c->background;
    CRThemeRGB selection;
    _cr_lookup_first(sc, "theme_selected_bg_color", NULL, c->highlight, &selection);
    if (accent || _cr_theme_contrast(selection, c->background) < 3) return;
    c->highlight = selection;
    _cr_lookup_first(sc, "theme_selected_fg_color", NULL, c->highlightText, &c->highlightText);
}
#endif

static void _cr_load_theme(void) {
    if (g_themeLoaded) return;
    if (!_cr_gtk_is_initialized()) return; /* what there is, asked again once GTK is up */
    CRTheme theme = {
        .windowBackground = { 0.95, 0.95, 0.95 },
        .windowForeground = { 0.12, 0.12, 0.12 },
        .viewBackground = { 1.0, 1.0, 1.0 },
        .viewForeground = { 0.12, 0.12, 0.12 },
        .accentBackground = { 0.21, 0.52, 0.89 },
        .accentForeground = { 1.0, 1.0, 1.0 },
    };

    static BOOL observing;
    if (!observing) {
        observing = YES;
        GtkSettings *s = gtk_settings_get_default();
        if (s) {
            g_signal_connect(s, "notify::gtk-theme-name", G_CALLBACK(_cr_theme_changed), NULL);
            g_signal_connect(s, "notify::gtk-application-prefer-dark-theme", G_CALLBACK(_cr_prefer_dark_notify), NULL);
            g_signal_connect(s, "notify::gtk-font-name", G_CALLBACK(_cr_theme_changed), NULL);
            gboolean have = FALSE;
            g_object_get(s, "gtk-application-prefer-dark-theme", &have, NULL);
            g_userPreferDark = have;
            if (g_object_class_find_property(G_OBJECT_GET_CLASS(s), "gtk-interface-color-scheme")) {
                gint scheme = 0;
                g_object_get(s, "gtk-interface-color-scheme", &scheme, NULL);
                g_userColorScheme = scheme;
                g_signal_connect(s, "notify::gtk-interface-color-scheme", G_CALLBACK(_cr_theme_changed), NULL);
            }
#if CR_GTK == 3
            _cr_iface_settings_init();
#endif
            g_darkSyncReady = YES;
            _cr_sync_dark_preference();
        }
    }
#if CR_GTK == 3
    const char *desktopAccent = _cr_desktop_accent_name();
    _cr_install_desktop_accent(desktopAccent);
    _cr_fit_slider_knob();
#endif

    static GtkWidget *probe;
    if (!probe) {
        probe = gtk_label_new("");
        g_object_ref_sink(probe);
    }
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS /* only for the named colours, see _cr_lookup_color */
    GtkStyleContext *sc = gtk_widget_get_style_context(probe);
    G_GNUC_END_IGNORE_DEPRECATIONS
    _cr_lookup_first(sc, "window_bg_color", "theme_bg_color", theme.windowBackground, &theme.windowBackground);
    _cr_lookup_first(sc, "window_fg_color", "theme_fg_color", theme.windowForeground, &theme.windowForeground);
    _cr_lookup_first(sc, "view_bg_color", "theme_base_color", theme.viewBackground, &theme.viewBackground);
    _cr_lookup_first(sc, "view_fg_color", "theme_text_color", theme.viewForeground, &theme.viewForeground);
    _cr_lookup_first(sc, _CR_THEME_ACCENT_BG_NAME, "theme_selected_bg_color", theme.accentBackground,
                     &theme.accentBackground);
    _cr_lookup_first(sc, _CR_THEME_ACCENT_FG_NAME, "theme_selected_fg_color", theme.accentForeground,
                     &theme.accentForeground);
#if CR_GTK == 3
    {
        /* the style sheet above has the accent as a named colour; the lookup may still give the previous one */
        double r, g, b;
        if (desktopAccent && _CRAccentColorNamed(desktopAccent, &r, &g, &b)) {
            theme.accentBackground = (CRThemeRGB){ r, g, b };
            theme.accentForeground = (CRThemeRGB){ 1.0, 1.0, 1.0 };
        }
    }
    if (_cr_theme_name_has_contrast()) _cr_take_contrast(&theme, sc, desktopAccent != NULL);
#endif
    /* the colours of a variant GTK is still loading are the old ones: the appearance of NSApp is not taken from them */
    theme.dark = g_appearanceOverride >= 0 ? g_appearanceOverride == 1
        : (0.299 * theme.windowBackground.r + 0.587 * theme.windowBackground.g
           + 0.114 * theme.windowBackground.b) < 0.5;
    g_theme = theme;
    NSString *family = @"Sans";
    GtkSettings *fontSettings = gtk_settings_get_default();
    if (fontSettings) {
        gchar *fontStr = NULL;
        g_object_get(fontSettings, "gtk-font-name", &fontStr, NULL);
        if (fontStr && fontStr[0]) {
            PangoFontDescription *desc = pango_font_description_from_string(fontStr);
            if (desc) {
                const char *fam = pango_font_description_get_family(desc);
                if (fam && fam[0]) {
                    family = [NSString stringWithUTF8String:fam];
                }
                pango_font_description_free(desc);
            }
        }
        g_free(fontStr);
    }
    _cr_set_font_family(family);
    g_themeLoaded = YES;
    /* Colours handed out before GTK was up have the defaults: bring them to the real values once */
    static BOOL realLoaded;
    if (!realLoaded) {
        realLoaded = YES;
        _CRColorsRefresh();
    }
}

const CRTheme *_crb_theme(void) {
    if (_CRIsMainThread()) _cr_load_theme();
    return &g_theme;
}

NSString *_crb_system_font_family(void) {
    if (_CRIsMainThread()) _cr_load_theme();
    pthread_mutex_lock(&g_fontFamilyLock);
    NSString *family = g_themeFontFamily;
    pthread_mutex_unlock(&g_fontFamilyLock);
    return family ?: @"Sans";
}
