/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSGraphicsContext.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSBezierPath.h>
#import <cairo.h>
#import "gtk/_cr_gtk.h"
#import <pango/pangocairo.h>
#import <math.h>
#import <stdlib.h>

typedef struct {
    double r, g, b, a;
} _CRColorRGBA;

typedef struct {
    _CRColorRGBA fill;
    _CRColorRGBA stroke;
} _CRGraphicsState;

#define CR_MAX_GSTATE_DEPTH 64
#define CR_MAX_CONTEXT_DEPTH 16

@interface NSGraphicsContext () {
@public
    cairo_t *_cr;
    _CRGraphicsState _stateStack[CR_MAX_GSTATE_DEPTH];
    int _stateTop;
}
@end

static NSGraphicsContext *g_contextStack[CR_MAX_CONTEXT_DEPTH];
static int g_contextDepth = 0;

/* Internal C entry points called by NSView draw handler */
void _CRGraphicsContextPushCairo(void *cairoCtx, CGFloat height, BOOL flipped) {
    if (g_contextDepth >= CR_MAX_CONTEXT_DEPTH || !cairoCtx) {
        return;
    }
    cairo_t *cr = (cairo_t *)cairoCtx;
    cairo_save(cr);
    /* Cairo and GTK have (0, 0) at the top left, which is what a flipped view expects. Any other view
       gets the Y axis flipped so (0, 0) is bottom-left like macOS AppKit. Text and image drawing look at
       the matrix to see which way Y points. */
    if (!flipped) {
        cairo_translate(cr, 0.0, (double)height);
        cairo_scale(cr, 1.0, -1.0);
    }

    NSGraphicsContext *ctx = [[NSGraphicsContext alloc] init];
    ctx->_cr = cr;
    ctx->_stateTop = 0;
    ctx->_stateStack[0].fill = (_CRColorRGBA){ 0.0, 0.0, 0.0, 1.0 };
    ctx->_stateStack[0].stroke = (_CRColorRGBA){ 0.0, 0.0, 0.0, 1.0 };

    g_contextStack[g_contextDepth++] = ctx;
}

void _CRGraphicsContextPop(void) {
    if (g_contextDepth <= 0) {
        return;
    }
    NSGraphicsContext *ctx = g_contextStack[--g_contextDepth];
    g_contextStack[g_contextDepth] = nil;
    if (ctx && ctx->_cr) {
        cairo_restore(ctx->_cr);
        ctx->_cr = NULL;
    }
}

@implementation NSGraphicsContext

+ (NSGraphicsContext *)currentContext {
    if (g_contextDepth <= 0) {
        return nil;
    }
    return g_contextStack[g_contextDepth - 1];
}

+ (void)saveGraphicsState {
    [[self currentContext] saveGraphicsState];
}

+ (void)restoreGraphicsState {
    [[self currentContext] restoreGraphicsState];
}

- (CGContextRef)CGContext {
    return (CGContextRef)_cr;
}

- (void)saveGraphicsState {
    if (_cr) {
        cairo_save(_cr);
    }
    if (_stateTop + 1 < CR_MAX_GSTATE_DEPTH) {
        _stateStack[_stateTop + 1] = _stateStack[_stateTop];
        _stateTop++;
    }
}

- (void)restoreGraphicsState {
    if (_stateTop > 0) {
        _stateTop--;
    }
    if (_cr) {
        cairo_restore(_cr);
    }
}

@end

/* --- Theme colours: the semantic NSColors come from the GTK theme --- */

typedef struct { double r, g, b; } _CRRGB;

static BOOL g_themeLoaded = NO;
static BOOL g_themeDark = NO;
static NSString *g_themeFontFamily = nil;
static _CRRGB g_themeWindowBg, g_themeWindowFg, g_themeViewBg, g_themeViewFg, g_themeAccentBg, g_themeAccentFg;

static BOOL _cr_lookup_color(GtkStyleContext *sc, const char *name, _CRRGB *out) {
    GdkRGBA c;
    if (!gtk_style_context_lookup_color(sc, name, &c)) return NO;
    out->r = c.red; out->g = c.green; out->b = c.blue;
    return YES;
}

static void _cr_lookup_first(GtkStyleContext *sc, const char *a, const char *b, _CRRGB fallback, _CRRGB *out) {
    if (_cr_lookup_color(sc, a, out)) return;
    if (b && _cr_lookup_color(sc, b, out)) return;
    *out = fallback;
}

@interface NSColor (CRDynamic)
+ (void)_crRefreshDynamic;
@end

extern void _CRRetintTemplateImages(void);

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
    if (g_themeDark) _cr_gtk_add_class(window, "cr-dark");
    else _cr_gtk_remove_class(window, "cr-dark");
}

static gboolean _cr_theme_apply(gpointer data) {
    (void)data;
    g_themeLoaded = NO;
    _cr_load_theme();
    [NSColor _crRefreshDynamic];
    _CRRetintTemplateImages();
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
#endif

void _CRSetAppearanceOverride(int dark) {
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

static void _cr_load_theme(void) {
    if (g_themeLoaded) return;
    g_themeWindowBg = (_CRRGB){ 0.95, 0.95, 0.95 };
    g_themeWindowFg = (_CRRGB){ 0.12, 0.12, 0.12 };
    g_themeViewBg = (_CRRGB){ 1.0, 1.0, 1.0 };
    g_themeViewFg = (_CRRGB){ 0.12, 0.12, 0.12 };
    g_themeAccentBg = (_CRRGB){ 0.21, 0.52, 0.89 };
    g_themeAccentFg = (_CRRGB){ 1.0, 1.0, 1.0 };
    if (!_cr_gtk_is_initialized()) return; /* the defaults, asked again once GTK is up */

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
#endif

    static GtkWidget *probe;
    if (!probe) {
        probe = gtk_label_new("");
        g_object_ref_sink(probe);
    }
    GtkStyleContext *sc = gtk_widget_get_style_context(probe);
    _cr_lookup_first(sc, "window_bg_color", "theme_bg_color", g_themeWindowBg, &g_themeWindowBg);
    _cr_lookup_first(sc, "window_fg_color", "theme_fg_color", g_themeWindowFg, &g_themeWindowFg);
    _cr_lookup_first(sc, "view_bg_color", "theme_base_color", g_themeViewBg, &g_themeViewBg);
    _cr_lookup_first(sc, "view_fg_color", "theme_text_color", g_themeViewFg, &g_themeViewFg);
    _cr_lookup_first(sc, _CR_THEME_ACCENT_BG_NAME, "theme_selected_bg_color", g_themeAccentBg, &g_themeAccentBg);
    _cr_lookup_first(sc, _CR_THEME_ACCENT_FG_NAME, "theme_selected_fg_color", g_themeAccentFg, &g_themeAccentFg);
#if CR_GTK == 3
    {
        /* the style sheet above has the accent as a named colour; the lookup may still give the previous one */
        double r, g, b;
        if (desktopAccent && _CRAccentColorNamed(desktopAccent, &r, &g, &b)) {
            g_themeAccentBg = (_CRRGB){ r, g, b };
            g_themeAccentFg = (_CRRGB){ 1.0, 1.0, 1.0 };
        }
    }
#endif
    /* the colours of a variant GTK is still loading are the old ones: the appearance of NSApp is not taken from them */
    g_themeDark = g_appearanceOverride >= 0 ? g_appearanceOverride == 1
        : (0.299 * g_themeWindowBg.r + 0.587 * g_themeWindowBg.g + 0.114 * g_themeWindowBg.b) < 0.5;
    g_themeFontFamily = @"Sans";
    GtkSettings *fontSettings = gtk_settings_get_default();
    if (fontSettings) {
        gchar *fontStr = NULL;
        g_object_get(fontSettings, "gtk-font-name", &fontStr, NULL);
        if (fontStr && fontStr[0]) {
            PangoFontDescription *desc = pango_font_description_from_string(fontStr);
            if (desc) {
                const char *fam = pango_font_description_get_family(desc);
                if (fam && fam[0]) {
                    g_themeFontFamily = [NSString stringWithUTF8String:fam];
                }
                pango_font_description_free(desc);
            }
        }
        g_free(fontStr);
    }
    g_themeLoaded = YES;
    /* Colours handed out before GTK was up have the defaults: bring them to the real values once */
    static BOOL realLoaded;
    if (!realLoaded) {
        realLoaded = YES;
        [NSColor _crRefreshDynamic];
    }
}

BOOL _CRThemeIsDark(void) {
    _cr_load_theme();
    return g_themeDark;
}

/* NSUserDefaults answers "AppleInterfaceStyle" from the theme */
__attribute__((constructor)) static void _cr_install_theme_hook(void) {
    extern BOOL (*_CRThemeIsDarkHook)(void);
    _CRThemeIsDarkHook = _CRThemeIsDark;
}

NSString *_CRSystemFontFamily(void) {
    _cr_load_theme();
    return g_themeFontFamily ?: @"Sans";
}

static NSColor *_cr_mix(_CRRGB a, _CRRGB b, double f) {
    return [NSColor colorWithRed:a.r * (1.0 - f) + b.r * f
                           green:a.g * (1.0 - f) + b.g * f
                            blue:a.b * (1.0 - f) + b.b * f
                           alpha:1.0];
}

static NSColor *_cr_rgb(_CRRGB c) {
    return [NSColor colorWithRed:c.r green:c.g blue:c.b alpha:1.0];
}

static NSMutableDictionary<NSString *, NSColor *> *g_dynColors;
static NSMutableDictionary<NSString *, id> *g_dynBlocks;

static NSColor *_cr_dyn(SEL sel, NSColor *(^compute)(void)) {
    if (!g_dynColors) {
        g_dynColors = [NSMutableDictionary dictionary];
        g_dynBlocks = [NSMutableDictionary dictionary];
    }
    NSString *key = NSStringFromSelector(sel);
    NSColor *c = g_dynColors[key];
    if (!c) {
        c = compute();
        g_dynColors[key] = c;
        g_dynBlocks[key] = [compute copy];
    }
    return c;
}

@implementation NSColor {
    CGFloat _r, _g, _b, _a;
}

+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    NSColor *c = [[self alloc] init];
    if (c) {
        c->_r = red;
        c->_g = green;
        c->_b = blue;
        c->_a = alpha;
    }
    return c;
}

+ (NSColor *)colorWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    return [self colorWithRed:red green:green blue:blue alpha:alpha];
}

+ (NSColor *)colorWithDeviceRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    return [self colorWithRed:red green:green blue:blue alpha:alpha];
}

+ (NSColor *)colorWithColorSpace:(id)space components:(const CGFloat *)components count:(NSInteger)numberOfComponents {
    (void)space;
    CGFloat r = (components && numberOfComponents > 0) ? components[0] : 0.0;
    CGFloat g = (components && numberOfComponents > 1) ? components[1] : r;
    CGFloat b = (components && numberOfComponents > 2) ? components[2] : r;
    CGFloat a = (components && numberOfComponents > 3) ? components[3] : 1.0;
    return [self colorWithRed:r green:g blue:b alpha:a];
}

+ (NSColor *)colorWithPatternImage:(id)image {
    (void)image;
    return [self clearColor];
}

+ (NSColor *)colorWithHue:(CGFloat)hue saturation:(CGFloat)saturation brightness:(CGFloat)brightness alpha:(CGFloat)alpha {
    CGFloat h = fmod(hue, 1.0);
    if (h < 0.0) h += 1.0;
    CGFloat s = saturation, v = brightness;
    int i = (int)floor(h * 6.0);
    CGFloat f = h * 6.0 - (CGFloat)i;
    CGFloat p = v * (1.0 - s);
    CGFloat q = v * (1.0 - f * s);
    CGFloat t = v * (1.0 - (1.0 - f) * s);
    CGFloat r = 0, g = 0, b = 0;
    switch (i % 6) {
        case 0: r = v; g = t; b = p; break;
        case 1: r = q; g = v; b = p; break;
        case 2: r = p; g = v; b = t; break;
        case 3: r = p; g = q; b = v; break;
        case 4: r = t; g = p; b = v; break;
        case 5: r = v; g = p; b = q; break;
    }
    return [self colorWithRed:r green:g blue:b alpha:alpha];
}

+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha {
    return [self colorWithRed:white green:white blue:white alpha:alpha];
}

+ (NSArray<NSColor *> *)controlAlternatingRowBackgroundColors {
    _cr_load_theme();
    return @[ _cr_rgb(g_themeViewBg), _cr_mix(g_themeViewBg, g_themeViewFg, 0.04) ];
}

+ (NSArray<NSColor *> *)alternatingContentBackgroundColors {
    return [self controlAlternatingRowBackgroundColors];
}

+ (NSColor *)blackColor { return [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:1.0]; }
+ (NSColor *)whiteColor { return [self colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0]; }
+ (NSColor *)clearColor { return [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0]; }
+ (NSColor *)grayColor { return [self colorWithRed:0.5 green:0.5 blue:0.5 alpha:1.0]; }
+ (NSColor *)lightGrayColor { return [self colorWithRed:0.67 green:0.67 blue:0.67 alpha:1.0]; }
+ (NSColor *)darkGrayColor { return [self colorWithRed:0.33 green:0.33 blue:0.33 alpha:1.0]; }
+ (NSColor *)redColor { return [self colorWithRed:1.0 green:0.0 blue:0.0 alpha:1.0]; }
+ (NSColor *)greenColor { return [self colorWithRed:0.0 green:1.0 blue:0.0 alpha:1.0]; }
+ (NSColor *)blueColor { return [self colorWithRed:0.0 green:0.0 blue:1.0 alpha:1.0]; }
+ (NSColor *)orangeColor { return [self colorWithRed:1.0 green:0.5 blue:0.0 alpha:1.0]; }

/* The semantic colours are one long-lived object each, updated in place when the theme changes */
#define CR_DYN(expr) return _cr_dyn(_cmd, ^NSColor *{ _cr_load_theme(); return (expr); })
+ (NSColor *)labelColor { CR_DYN(_cr_rgb(g_themeViewFg)); }
+ (NSColor *)secondaryLabelColor { CR_DYN(_cr_mix(g_themeViewBg, g_themeViewFg, 0.62)); }
+ (NSColor *)tertiaryLabelColor { CR_DYN(_cr_mix(g_themeViewBg, g_themeViewFg, 0.45)); }
+ (NSColor *)quaternaryLabelColor { CR_DYN(_cr_mix(g_themeViewBg, g_themeViewFg, 0.25)); }
+ (NSColor *)textColor { return [self labelColor]; }
+ (NSColor *)textBackgroundColor { CR_DYN(_cr_rgb(g_themeViewBg)); }
+ (NSColor *)controlBackgroundColor { CR_DYN(_cr_rgb(g_themeViewBg)); }
+ (NSColor *)windowBackgroundColor { CR_DYN(_cr_rgb(g_themeWindowBg)); }
+ (NSColor *)selectedContentBackgroundColor { CR_DYN(_cr_rgb(g_themeAccentBg)); }
+ (NSColor *)alternateSelectedControlColor { return [self selectedContentBackgroundColor]; }
+ (NSColor *)selectedControlColor { CR_DYN(_cr_mix(g_themeViewBg, g_themeAccentBg, 0.35)); }
+ (NSColor *)selectedTextBackgroundColor { return [self selectedControlColor]; }
+ (NSColor *)separatorColor { CR_DYN(_cr_mix(g_themeViewBg, g_themeViewFg, 0.16)); }
+ (NSColor *)controlTextColor { return [self labelColor]; }
+ (NSColor *)alternateSelectedControlTextColor { CR_DYN(_cr_rgb(g_themeAccentFg)); }
+ (NSColor *)gridColor { CR_DYN(_cr_mix(g_themeViewBg, g_themeViewFg, 0.10)); }
+ (NSColor *)headerColor { CR_DYN(_cr_mix(g_themeViewBg, g_themeViewFg, 0.34)); }
+ (NSColor *)headerTextColor { return [self labelColor]; }
+ (NSColor *)controlColor { CR_DYN(_cr_mix(g_themeWindowBg, g_themeWindowFg, 0.06)); }
+ (NSColor *)controlShadowColor { CR_DYN(_cr_mix(g_themeViewBg, g_themeViewFg, 0.40)); }
+ (NSColor *)unemphasizedSelectedContentBackgroundColor { CR_DYN(_cr_mix(g_themeViewBg, g_themeViewFg, 0.22)); }
+ (NSColor *)secondarySelectedControlColor { return [self unemphasizedSelectedContentBackgroundColor]; }
+ (NSColor *)placeholderTextColor { return [self tertiaryLabelColor]; }
+ (NSColor *)underPageBackgroundColor { CR_DYN(_cr_mix(g_themeWindowBg, g_themeWindowFg, 0.08)); }
+ (NSColor *)systemGrayColor { CR_DYN(_cr_mix(g_themeViewBg, g_themeViewFg, 0.50)); }

/* The named system colours, the values macOS has for them in the light and in the dark appearance */
static NSColor *_cr_named(int lr, int lg, int lb, int dr, int dg, int db) {
    return g_themeDark ? [NSColor colorWithRed:dr / 255.0 green:dg / 255.0 blue:db / 255.0 alpha:1.0]
                       : [NSColor colorWithRed:lr / 255.0 green:lg / 255.0 blue:lb / 255.0 alpha:1.0];
}
+ (NSColor *)systemRedColor { CR_DYN(_cr_named(255, 59, 48, 255, 69, 58)); }
+ (NSColor *)systemOrangeColor { CR_DYN(_cr_named(255, 149, 0, 255, 159, 10)); }
+ (NSColor *)systemYellowColor { CR_DYN(_cr_named(255, 204, 0, 255, 214, 10)); }
+ (NSColor *)systemGreenColor { CR_DYN(_cr_named(52, 199, 89, 48, 209, 88)); }
+ (NSColor *)systemTealColor { CR_DYN(_cr_named(48, 176, 199, 64, 200, 224)); }
+ (NSColor *)systemBlueColor { CR_DYN(_cr_named(0, 122, 255, 10, 132, 255)); }
+ (NSColor *)systemIndigoColor { CR_DYN(_cr_named(88, 86, 214, 94, 92, 230)); }
+ (NSColor *)systemPurpleColor { CR_DYN(_cr_named(175, 82, 222, 191, 90, 242)); }
+ (NSColor *)systemPinkColor { CR_DYN(_cr_named(255, 45, 85, 255, 55, 95)); }
+ (NSColor *)systemBrownColor { CR_DYN(_cr_named(162, 132, 94, 172, 142, 104)); }
+ (NSColor *)systemMintColor { CR_DYN(_cr_named(0, 199, 190, 99, 230, 226)); }
+ (NSColor *)systemCyanColor { CR_DYN(_cr_named(50, 173, 230, 100, 210, 255)); }

+ (void)_crRefreshDynamic {
    for (NSString *key in [g_dynColors allKeys]) {
        NSColor *(^compute)(void) = g_dynBlocks[key];
        NSColor *fresh = compute ? compute() : nil;
        NSColor *c = g_dynColors[key];
        if (fresh && c) {
            c->_r = fresh->_r; c->_g = fresh->_g; c->_b = fresh->_b; c->_a = fresh->_a;
        }
    }
}
+ (NSColor *)controlAccentColor { return [self selectedContentBackgroundColor]; }

- (NSColor *)colorWithAlphaComponent:(CGFloat)alpha {
    return [NSColor colorWithRed:_r green:_g blue:_b alpha:alpha];
}

- (NSColor *)colorUsingColorSpace:(id)space {
    (void)space;
    return self;
}

- (NSColor *)shadowWithLevel:(CGFloat)val {
    CGFloat f = 1.0 - (val < 0.0 ? 0.0 : (val > 1.0 ? 1.0 : val));
    return [NSColor colorWithRed:_r * f green:_g * f blue:_b * f alpha:_a];
}

- (NSColor *)highlightWithLevel:(CGFloat)val {
    CGFloat f = (val < 0.0 ? 0.0 : (val > 1.0 ? 1.0 : val));
    return [NSColor colorWithRed:_r + (1.0 - _r) * f
                           green:_g + (1.0 - _g) * f
                            blue:_b + (1.0 - _b) * f
                           alpha:_a];
}

- (NSColor *)blendedColorWithFraction:(CGFloat)fraction ofColor:(NSColor *)color {
    if (!color) return self;
    CGFloat f = (fraction < 0.0 ? 0.0 : (fraction > 1.0 ? 1.0 : fraction));
    CGFloat inv = 1.0 - f;
    return [NSColor colorWithRed:_r * inv + color.redComponent * f
                           green:_g * inv + color.greenComponent * f
                            blue:_b * inv + color.blueComponent * f
                           alpha:_a * inv + color.alphaComponent * f];
}

- (CGColorRef)CGColor {
    return (__bridge CGColorRef)self;
}

- (CGFloat)redComponent { return _r; }
- (CGFloat)greenComponent { return _g; }
- (CGFloat)blueComponent { return _b; }
- (CGFloat)alphaComponent { return _a; }

- (void)getComponents:(CGFloat *)components {
    if (!components) return;
    components[0] = _r;
    components[1] = _g;
    components[2] = _b;
    components[3] = _a;
}

- (void)getRed:(CGFloat *)red green:(CGFloat *)green blue:(CGFloat *)blue alpha:(CGFloat *)alpha {
    if (red) *red = _r;
    if (green) *green = _g;
    if (blue) *blue = _b;
    if (alpha) *alpha = _a;
}

- (void)getHue:(CGFloat *)hue saturation:(CGFloat *)saturation brightness:(CGFloat *)brightness alpha:(CGFloat *)alpha {
    CGFloat maxV = _r > _g ? (_r > _b ? _r : _b) : (_g > _b ? _g : _b);
    CGFloat minV = _r < _g ? (_r < _b ? _r : _b) : (_g < _b ? _g : _b);
    CGFloat d = maxV - minV;
    CGFloat h = 0.0;
    if (d > 1e-6) {
        if (maxV == _r) h = fmod((_g - _b) / d + 6.0, 6.0) / 6.0;
        else if (maxV == _g) h = ((_b - _r) / d + 2.0) / 6.0;
        else h = ((_r - _g) / d + 4.0) / 6.0;
    }
    if (hue) *hue = h;
    if (saturation) *saturation = maxV > 1e-6 ? (d / maxV) : 0.0;
    if (brightness) *brightness = maxV;
    if (alpha) *alpha = _a;
}

- (void)setFill {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (ctx) {
        ctx->_stateStack[ctx->_stateTop].fill = (_CRColorRGBA){ _r, _g, _b, _a };
    }
}

- (void)setStroke {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (ctx) {
        ctx->_stateStack[ctx->_stateTop].stroke = (_CRColorRGBA){ _r, _g, _b, _a };
    }
}

- (void)set {
    [self setFill];
    [self setStroke];
}

@end

typedef enum {
    _CRPathOpMoveTo = 0,
    _CRPathOpLineTo = 1,
    _CRPathOpCurveTo = 2 /* x, y is the end point; x1, y1 and x2, y2 the control points */
} _CRPathOpType;

typedef struct {
    _CRPathOpType type;
    double x;
    double y;
    double x1;
    double y1;
    double x2;
    double y2;
} _CRPathOp;

static CGFloat g_defaultLineWidth = 1.0;

@implementation NSBezierPath {
    _CRPathOp *_ops;
    size_t _count;
    size_t _capacity;
}

+ (CGFloat)defaultLineWidth { return g_defaultLineWidth; }
+ (void)setDefaultLineWidth:(CGFloat)lineWidth { g_defaultLineWidth = lineWidth; }

- (instancetype)init {
    self = [super init];
    if (self) {
        _lineWidth = g_defaultLineWidth;
    }
    return self;
}

- (void)dealloc {
    free(_ops);
}

+ (NSBezierPath *)bezierPath {
    return [[self alloc] init];
}

+ (NSBezierPath *)bezierPathWithRect:(NSRect)rect {
    NSBezierPath *p = [self bezierPath];
    [p moveToPoint:NSMakePoint(rect.origin.x, rect.origin.y)];
    [p lineToPoint:NSMakePoint(rect.origin.x + rect.size.width, rect.origin.y)];
    [p lineToPoint:NSMakePoint(rect.origin.x + rect.size.width, rect.origin.y + rect.size.height)];
    [p lineToPoint:NSMakePoint(rect.origin.x, rect.origin.y + rect.size.height)];
    [p lineToPoint:NSMakePoint(rect.origin.x, rect.origin.y)];
    return p;
}

+ (NSBezierPath *)bezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)xRadius yRadius:(CGFloat)yRadius {
    CGFloat rx = xRadius, ry = yRadius;
    if (rx > rect.size.width / 2) rx = rect.size.width / 2;
    if (ry > rect.size.height / 2) ry = rect.size.height / 2;
    if (rx <= 0.0 || ry <= 0.0) return [self bezierPathWithRect:rect];

    /* Paths only have lines: each corner is a quarter ellipse of short segments */
    NSBezierPath *p = [self bezierPath];
    const int segs = 10;
    CGFloat minX = rect.origin.x, minY = rect.origin.y;
    CGFloat maxX = minX + rect.size.width, maxY = minY + rect.size.height;
    /* corner centres and the start angle of each quarter, going round counter-clockwise from the bottom right */
    CGFloat cx[4] = { maxX - rx, maxX - rx, minX + rx, minX + rx };
    CGFloat cy[4] = { minY + ry, maxY - ry, maxY - ry, minY + ry };
    for (int c = 0; c < 4; c++) {
        for (int i = 0; i <= segs; i++) {
            double a = (M_PI / 2.0) * ((double)c - 1.0 + (double)i / (double)segs);
            NSPoint pt = NSMakePoint(cx[c] + cos(a) * rx, cy[c] + sin(a) * ry);
            if (c == 0 && i == 0) [p moveToPoint:pt];
            else [p lineToPoint:pt];
        }
    }
    [p lineToPoint:NSMakePoint(maxX - rx, minY)]; /* back to the start */
    return p;
}

+ (void)strokeLineFromPoint:(NSPoint)point1 toPoint:(NSPoint)point2 {
    NSBezierPath *p = [self bezierPath];
    [p moveToPoint:point1];
    [p lineToPoint:point2];
    [p stroke];
}

+ (NSBezierPath *)bezierPathWithOvalInRect:(NSRect)rect {
    NSBezierPath *p = [self bezierPath];
    double cx = rect.origin.x + rect.size.width * 0.5;
    double cy = rect.origin.y + rect.size.height * 0.5;
    double rx = rect.size.width * 0.5;
    double ry = rect.size.height * 0.5;
    const int segs = 32;
    for (int i = 0; i <= segs; i++) {
        double a = (2.0 * 3.14159265358979323846 * (double)i) / (double)segs;
        NSPoint pt = NSMakePoint(cx + cos(a) * rx, cy + sin(a) * ry);
        if (i == 0) [p moveToPoint:pt];
        else [p lineToPoint:pt];
    }
    return p;
}

+ (void)fillRect:(NSRect)rect {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr) {
        return;
    }
    _CRColorRGBA c = ctx->_stateStack[ctx->_stateTop].fill;
    cairo_set_source_rgba(ctx->_cr, c.r, c.g, c.b, c.a);
    cairo_rectangle(ctx->_cr, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_fill(ctx->_cr);
}

+ (void)strokeRect:(NSRect)rect {
    NSBezierPath *p = [self bezierPathWithRect:rect];
    [p stroke];
}

void NSRectFill(NSRect rect) {
    [NSBezierPath fillRect:rect];
}

- (void)_appendOp:(_CRPathOpType)type point:(NSPoint)point {
    if (_count == _capacity) {
        size_t newCap = _capacity ? _capacity * 2 : 32;
        _CRPathOp *next = (_CRPathOp *)realloc(_ops, newCap * sizeof(_CRPathOp));
        if (!next) {
            return;
        }
        _ops = next;
        _capacity = newCap;
    }
    _ops[_count].type = type;
    _ops[_count].x = point.x;
    _ops[_count].y = point.y;
    _count++;
}

- (void)moveToPoint:(NSPoint)point {
    [self _appendOp:_CRPathOpMoveTo point:point];
}

- (void)lineToPoint:(NSPoint)point {
    [self _appendOp:_CRPathOpLineTo point:point];
}

- (void)curveToPoint:(NSPoint)endPoint controlPoint1:(NSPoint)controlPoint1 controlPoint2:(NSPoint)controlPoint2 {
    [self _appendOp:_CRPathOpCurveTo point:endPoint];
    _ops[_count - 1].x1 = controlPoint1.x;
    _ops[_count - 1].y1 = controlPoint1.y;
    _ops[_count - 1].x2 = controlPoint2.x;
    _ops[_count - 1].y2 = controlPoint2.y;
}

- (void)appendBezierPathWithRect:(NSRect)rect {
    [self moveToPoint:NSMakePoint(rect.origin.x, rect.origin.y)];
    [self lineToPoint:NSMakePoint(rect.origin.x + rect.size.width, rect.origin.y)];
    [self lineToPoint:NSMakePoint(rect.origin.x + rect.size.width, rect.origin.y + rect.size.height)];
    [self lineToPoint:NSMakePoint(rect.origin.x, rect.origin.y + rect.size.height)];
    [self lineToPoint:NSMakePoint(rect.origin.x, rect.origin.y)];
}

- (void)setClip {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr || _count == 0) return;
    [self _replayOnCairo:ctx->_cr];
    cairo_clip(ctx->_cr);
}

- (void)_replayOnCairo:(cairo_t *)cr {
    cairo_new_path(cr);
    for (size_t i = 0; i < _count; i++) {
        if (_ops[i].type == _CRPathOpMoveTo) {
            cairo_move_to(cr, _ops[i].x, _ops[i].y);
        } else if (_ops[i].type == _CRPathOpCurveTo) {
            /* without a current point (AppKit raises there) the curve starts at its first control point */
            if (!cairo_has_current_point(cr)) cairo_move_to(cr, _ops[i].x1, _ops[i].y1);
            cairo_curve_to(cr, _ops[i].x1, _ops[i].y1, _ops[i].x2, _ops[i].y2, _ops[i].x, _ops[i].y);
        } else {
            cairo_line_to(cr, _ops[i].x, _ops[i].y);
        }
    }
}

/* The width of a hairline (line width 0) in user units of the cairo context: one device pixel (CoreGraphics.m) */
extern double _CRHairlineWidth(cairo_t *cr);

- (void)stroke {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr || _count == 0) {
        return;
    }
    _CRColorRGBA c = ctx->_stateStack[ctx->_stateTop].stroke;
    cairo_set_source_rgba(ctx->_cr, c.r, c.g, c.b, c.a);
    /* width 0 is a hairline: one device pixel (cairo would draw nothing) */
    cairo_set_line_width(ctx->_cr, _lineWidth > 0.0 ? _lineWidth : _CRHairlineWidth(ctx->_cr));
    cairo_set_line_join(ctx->_cr, CAIRO_LINE_JOIN_ROUND);
    cairo_set_line_cap(ctx->_cr, CAIRO_LINE_CAP_ROUND);
    [self _replayOnCairo:ctx->_cr];
    cairo_stroke(ctx->_cr);
}

- (void)fill {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr || _count == 0) {
        return;
    }
    _CRColorRGBA c = ctx->_stateStack[ctx->_stateTop].fill;
    cairo_set_source_rgba(ctx->_cr, c.r, c.g, c.b, c.a);
    [self _replayOnCairo:ctx->_cr];
    cairo_fill(ctx->_cr);
}

@end

/* --- NSFont (Pango-backed) --- */

@implementation NSFont {
    NSString *_fontName;
    BOOL _isSystemFont;
}

- (NSString *)fontName {
    return _isSystemFont ? _CRSystemFontFamily() : (_fontName ?: _CRSystemFontFamily());
}

- (NSString *)familyName {
    return [self fontName];
}

+ (CGFloat)systemFontSize { return 13.0; }
+ (CGFloat)smallSystemFontSize { return 11.0; }
+ (CGFloat)labelFontSize { return 10.0; }

+ (CGFloat)systemFontSizeForControlSize:(NSUInteger)controlSize {
    if (controlSize == 1) return 11.0;
    if (controlSize == 2) return 9.0;
    return 13.0;
}

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize {
    NSFont *f = [[NSFont alloc] init];
    f->_isSystemFont = YES;
    f->_pointSize = fontSize > 0.0 ? fontSize : [self systemFontSize];
    f->_bold = NO;
    return f;
}

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight {
    NSFont *f = [self systemFontOfSize:fontSize];
    f->_bold = (weight >= 0.25);
    return f;
}

+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize {
    NSFont *f = [[NSFont alloc] init];
    f->_isSystemFont = YES;
    f->_pointSize = fontSize > 0.0 ? fontSize : [self systemFontSize];
    f->_bold = YES;
    return f;
}

+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight {
    NSFont *f = [self fontWithName:@"Monospace" size:fontSize];
    f->_bold = (weight >= 0.25);
    return f;
}

+ (NSFont *)monospacedDigitSystemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight {
    return [self systemFontOfSize:fontSize weight:weight];
}

+ (NSFont *)labelFontOfSize:(CGFloat)fontSize {
    return [self systemFontOfSize:(fontSize > 0.0 ? fontSize : [self labelFontSize])];
}

+ (NSFont *)controlContentFontOfSize:(CGFloat)fontSize {
    return [self systemFontOfSize:fontSize];
}

+ (NSFont *)toolTipsFontOfSize:(CGFloat)fontSize {
    return [self systemFontOfSize:(fontSize > 0.0 ? fontSize : 11.0)];
}

+ (NSFont *)menuFontOfSize:(CGFloat)fontSize {
    return [self systemFontOfSize:(fontSize > 0.0 ? fontSize : [self systemFontSize])];
}

+ (NSFont *)titleBarFontOfSize:(CGFloat)fontSize {
    return [self boldSystemFontOfSize:(fontSize > 0.0 ? fontSize : [self systemFontSize])];
}

+ (NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize {
    NSFont *f = [[NSFont alloc] init];
    if (fontName && fontName.length > 0) {
        f->_fontName = [fontName copy];
        f->_isSystemFont = NO;
    } else {
        f->_isSystemFont = YES;
    }
    f->_pointSize = fontSize > 0.0 ? fontSize : [self systemFontSize];
    f->_bold = NO;
    return f;
}

+ (NSFont *)preferredFontForTextStyle:(NSString *)style options:(NSDictionary *)options {
    (void)options;
    if (style && [style rangeOfString:@"Title1"].location != (NSUInteger)NSNotFound) return [self boldSystemFontOfSize:22.0];
    if (style && [style rangeOfString:@"Title3"].location != (NSUInteger)NSNotFound) return [self boldSystemFontOfSize:15.0];
    return [self systemFontOfSize:[self systemFontSize]];
}

@end

/* --- Pango + Cairo Text Drawing --- */

/* A flipped context has Y pointing down, like cairo's own default */
static BOOL _cr_context_is_flipped(cairo_t *cr) {
    cairo_matrix_t m;
    cairo_get_matrix(cr, &m);
    return m.yy > 0.0;
}

static PangoLayout *_cr_create_pango_layout(cairo_t *cr, NSString *text, NSDictionary *attrs, double maxWidth) {
    PangoLayout *layout = pango_cairo_create_layout(cr);
    pango_layout_set_text(layout, text ? [text UTF8String] : "", -1);

    NSFont *font = attrs ? [attrs objectForKey:NSFontAttributeName] : nil;
    NSString *fam = (font && font.fontName) ? font.fontName : _CRSystemFontFamily();
    PangoFontDescription *desc = pango_font_description_new();
    pango_font_description_set_family(desc, [fam UTF8String]);
    /* AppKit points are device pixels at 1x. Pango's plain size is in points scaled by the 96/72 screen
       resolution, which made every string a third too large. */
    pango_font_description_set_absolute_size(desc, (font ? font.pointSize : 13.0) * PANGO_SCALE);
    if (font && font.isBold) {
        pango_font_description_set_weight(desc, PANGO_WEIGHT_BOLD);
    }
    pango_layout_set_font_description(layout, desc);
    pango_font_description_free(desc);

    if (maxWidth > 0.0) {
        pango_layout_set_width(layout, (int)(maxWidth * PANGO_SCALE));
        pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END);
    }

    NSParagraphStyle *ps = attrs ? [attrs objectForKey:NSParagraphStyleAttributeName] : nil;
    if (ps) {
        if (ps.alignment == NSTextAlignmentCenter) pango_layout_set_alignment(layout, PANGO_ALIGN_CENTER);
        else if (ps.alignment == NSTextAlignmentRight) pango_layout_set_alignment(layout, PANGO_ALIGN_RIGHT);
        else pango_layout_set_alignment(layout, PANGO_ALIGN_LEFT);
    }
    return layout;
}

@implementation NSString (NSStringDrawing)

- (NSSize)sizeWithAttributes:(NSDictionary *)attrs {
    /* Measured on a surface without a device scale on purpose: Pango rounds the glyph positions in user space (whole
       points) whatever the device scale of the surface, so the width is the one the drawing gets in a window at
       scale 2 or 3 (the 1 point mismatch feared in HIDPI.6 does not occur; tests/test_hidpi.m checks it at 1 to 3) */
    cairo_surface_t *tmpSurf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
    cairo_t *cr = cairo_create(tmpSurf);
    PangoLayout *layout = _cr_create_pango_layout(cr, self, attrs, 0.0);
    int pw = 0, ph = 0;
    pango_layout_get_pixel_size(layout, &pw, &ph);
    g_object_unref(layout);
    cairo_destroy(cr);
    cairo_surface_destroy(tmpSurf);
    return NSMakeSize((CGFloat)pw, (CGFloat)ph);
}

- (void)drawAtPoint:(NSPoint)point withAttributes:(NSDictionary *)attrs {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr) return;

    cairo_t *cr = ctx->_cr;
    PangoLayout *layout = _cr_create_pango_layout(cr, self, attrs, 0.0);
    int pw = 0, ph = 0;
    pango_layout_get_pixel_size(layout, &pw, &ph);

    NSColor *color = (attrs ? [attrs objectForKey:NSForegroundColorAttributeName] : nil) ?: [NSColor labelColor];
    cairo_save(cr);
    cairo_set_source_rgba(cr, color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent);
    if (_cr_context_is_flipped(cr)) {
        cairo_translate(cr, point.x, point.y);
    } else {
        /* Unflip Y locally so Pango text draws upright in AppKit bottom-left coordinates */
        cairo_translate(cr, point.x, point.y + (double)ph);
        cairo_scale(cr, 1.0, -1.0);
    }
    pango_cairo_show_layout(cr, layout);
    cairo_restore(cr);
    g_object_unref(layout);
}

- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary *)attrs {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx || !ctx->_cr) return;

    cairo_t *cr = ctx->_cr;
    PangoLayout *layout = _cr_create_pango_layout(cr, self, attrs, rect.size.width);
    int pw = 0, ph = 0;
    pango_layout_get_pixel_size(layout, &pw, &ph);

    NSColor *color = (attrs ? [attrs objectForKey:NSForegroundColorAttributeName] : nil) ?: [NSColor labelColor];
    cairo_save(cr);
    cairo_rectangle(cr, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_clip(cr);
    cairo_set_source_rgba(cr, color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent);
    /* A single line in a rectangle about one line tall (a table row, a label) is centred vertically: the font
       here has a different line box from the macOS system font that the callers' row heights were made for */
    double dy = 0.0;
    if (pango_layout_get_line_count(layout) == 1 && rect.size.height > ph && rect.size.height < ph * 2.0) {
        dy = floor((rect.size.height - ph) / 2.0);
    }
    if (_cr_context_is_flipped(cr)) {
        cairo_translate(cr, rect.origin.x, rect.origin.y + dy);
    } else {
        cairo_translate(cr, rect.origin.x, rect.origin.y + rect.size.height - dy);
        cairo_scale(cr, 1.0, -1.0);
    }
    pango_cairo_show_layout(cr, layout);
    cairo_restore(cr);
    g_object_unref(layout);
}

@end

@implementation NSAttributedString (NSAttributedStringDrawing)

- (NSSize)size {
    return [self.string sizeWithAttributes:self.attributes];
}

- (void)drawAtPoint:(NSPoint)point {
    [self.string drawAtPoint:point withAttributes:self.attributes];
}

- (void)drawInRect:(NSRect)rect {
    [self.string drawInRect:rect withAttributes:self.attributes];
}

@end
