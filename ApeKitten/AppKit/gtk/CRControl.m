/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The peers of the controls on GTK (backend/_crb_control.h), the same for both versions: the font and sensitivity of
   any control, buttons, popup buttons, sliders, the progress indicator, the box's separator and the image view. Text fields are in
   CRTextField.m. */

#import "_cr_cg_gtk.h"
#import "_cr_internal_gtk.h"
#import "../backend/_crb_theme.h"
#import "../_CRModernMenu.h"
#import <objc/runtime.h>
#include <math.h>

/* --- Any control --- */

void _crb_control_set_enabled(CRViewPeer peer, BOOL enabled) {
    gtk_widget_set_sensitive(peer, enabled ? TRUE : FALSE);
}

/* A control's font is a CSS rule of its own on its widget (family when it is not the system font, absolute size,
   bold or normal). CSS font properties are inherited, so it reaches whatever text the widget shows: a label, the
   text of an entry, the label inside a button, however GTK builds them and whenever they are replaced. Without a
   font the rule is removed and the widget has the application default (13 px). */
/* The CSS declarations of a font, to be freed with g_free */
char *_cr_font_declarations(NSFont *font) {
    GString *css = g_string_new("");
    NSString *family = font.fontName;
    if (family.length > 0 && ![family isEqualToString:_CRSystemFontFamily()]) {
        /* a family name is data: keep quotes and backslashes out of the rule */
        NSString *clean = [[family stringByReplacingOccurrencesOfString:@"\"" withString:@""]
                           stringByReplacingOccurrencesOfString:@"\\" withString:@""];
        g_string_append_printf(css, "font-family: \"%s\"; ", [clean UTF8String]);
    }
    /* (NSString writes a decimal point, as CSS wants it, in any locale; GLib's printf the comma of a German one) */
    NSString *style = [NSString stringWithFormat:@"font-size: %gpx; font-weight: %s;%s", (double)font.pointSize,
                                                 font.isBold ? "bold" : "normal", font.isItalic ? " font-style: italic;" : ""];
    g_string_append(css, [style UTF8String]);
    return g_string_free(css, FALSE);
}

/* The declarations for a widget: those of the font, and for a label the height of AppKit's, a line of the font as
   AppKit sets it (16 points at 13: the line of the system font there is taller than GTK's 14 px) */
static char *_cr_widget_font_declarations(GtkWidget *w, NSFont *font) {
    char *declarations = _cr_font_declarations(font);
    if (!GTK_IS_LABEL(w)) return declarations;
    char *with = g_strdup_printf("%s min-height: %dpx;", declarations, (int)((double)font.pointSize * 16 / 13 + 0.5));
    g_free(declarations);
    return with;
}

/* GTK gives the text of a widget its font in a Pango context, which it makes when it is asked for (for a new text, or to
   measure it), and changes when the style of the widget has changed. A widget which is taken out of its window gets a new
   context: made out there, it has the font of a widget without a window, the desktop's (11 pt, which is 14.67 px, say), or
   the font which was set there. If the style is, back in the window, the one the widget had when it was last there, then
   for GTK nothing has changed, and the wrong font stays. So the font of the context is compared with the one of the
   style. */
static void _cr_widget_check_font(GtkWidget *w, gpointer data) {
#if CR_GTK == 3
    /* (a combo box: its items have the height of its font, see _cr_combo_style_cb) */
    gboolean text = GTK_IS_ENTRY(w) || GTK_IS_LABEL(w) || GTK_IS_CELL_VIEW(w) || GTK_IS_COMBO_BOX(w);
#else
    gboolean text = GTK_IS_TEXT(w) || GTK_IS_LABEL(w);
#endif
    if (text) {
        PangoContext *context = gtk_widget_get_pango_context(w);
        PangoContext *fresh = gtk_widget_create_pango_context(w); /* (from the style as it is now) */
        const PangoFontDescription *has = pango_context_get_font_description(context);
        const PangoFontDescription *wants = pango_context_get_font_description(fresh);
        if (has && wants && !pango_font_description_equal(has, wants)) {
#if CR_GTK == 3
            g_signal_emit_by_name(w, "style-updated"); /* (the widget takes everything from its style again) */
#else
            pango_context_set_font_description(context, wants); /* (its layouts notice it) */
            gtk_widget_queue_resize(w);
#endif
        }
        g_object_unref(fresh);
    }
    _cr_gtk_foreach_child(w, _cr_widget_check_font, data);
}

static void _cr_widget_check_font_in_window(GtkWidget *w) {
#if CR_GTK == 3
    if (gtk_widget_is_toplevel(gtk_widget_get_toplevel(w))) _cr_widget_check_font(w, NULL);
#else
    if (gtk_widget_get_root(w)) _cr_widget_check_font(w, NULL);
#endif
}

#if CR_GTK == 3
static void _cr_widget_window_changed_cb(GtkWidget *w, GtkWidget *previous, gpointer data) {
    (void)previous;
    (void)data;
    _cr_widget_check_font_in_window(w);
}
#else
static void _cr_widget_window_changed_cb(GtkWidget *w, GParamSpec *pspec, gpointer data) {
    (void)pspec;
    (void)data;
    _cr_widget_check_font_in_window(w);
}
#endif

void _cr_widget_keep_font(GtkWidget *w) {
    _cr_widget_check_font(w, NULL); /* (its text may be older than its style class) */
    g_signal_connect(w, CR_GTK == 3 ? "hierarchy-changed" : "notify::root", G_CALLBACK(_cr_widget_window_changed_cb), NULL);
}

#if CR_GTK == 3
static void _cr_widget_apply_font(GtkWidget *w, NSFont *font) {
    if (!w) return;
    GtkStyleContext *sc = gtk_widget_get_style_context(w);
    GtkCssProvider *old = (GtkCssProvider *)g_object_get_data(G_OBJECT(w), "cr-font-provider");
    if (old) {
        gtk_style_context_remove_provider(sc, GTK_STYLE_PROVIDER(old));
        g_object_set_data(G_OBJECT(w), "cr-font-provider", NULL); /* releases the provider */
    }
    if (!font) return;
    char *declarations = _cr_widget_font_declarations(w, font);
    char *css = g_strdup_printf("* { %s }", declarations);
    GtkCssProvider *provider = gtk_css_provider_new();
    _cr_gtk_css_load(provider, css);
    g_free(css);
    g_free(declarations);
    gtk_style_context_add_provider(sc, GTK_STYLE_PROVIDER(provider), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    g_object_set_data_full(G_OBJECT(w), "cr-font-provider", provider, g_object_unref);
}
#else
/* GTK 4 deprecates the style providers of a single widget: each distinct font is a rule of an application-wide style
   sheet, selected by a style class of its own which the widget carries. */
static void _cr_widget_apply_font(GtkWidget *w, NSFont *font) {
    static GHashTable *classes; /* declarations -> class name, kept for the life of the program like the rules */
    if (!w) return;
    const char *old = g_object_get_data(G_OBJECT(w), "cr-font-class");
    if (old) {
        gtk_widget_remove_css_class(w, old);
        g_object_set_data(G_OBJECT(w), "cr-font-class", NULL);
    }
    if (!font) return;
    if (!classes) classes = g_hash_table_new(g_str_hash, g_str_equal);
    char *declarations = _cr_widget_font_declarations(w, font);
    char *name = g_hash_table_lookup(classes, declarations);
    if (name) {
        g_free(declarations);
    } else {
        name = g_strdup_printf("cr-font-%u", g_hash_table_size(classes));
        char *css = g_strdup_printf(".%s { %s }", name, declarations);
        GtkCssProvider *provider = gtk_css_provider_new();
        _cr_gtk_css_load(provider, css);
        g_free(css);
        _cr_gtk_css_install_screen(provider, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
        g_object_unref(provider); /* the display holds it */
        g_hash_table_insert(classes, declarations, name);
    }
    gtk_widget_add_css_class(w, name);
    g_object_set_data(G_OBJECT(w), "cr-font-class", name);
}
#endif

void _crb_control_set_font(CRViewPeer peer, NSFont *font) {
    _cr_widget_apply_font(peer, font);
    if (!peer) return;
    /* (also here: the font can become again the one the widget had when it was last in the window, and a widget which is
       in none is measured with it) */
    _cr_widget_check_font(peer, NULL);
    gtk_widget_queue_resize(peer);
}

/* --- Buttons --- */

static void _cr_button_clicked_cb(GtkWidget *w, gpointer user_data) {
    if (g_object_get_data(G_OBJECT(w), "cr-is-radio") && !_cr_gtk_check_get_active(w)) {
        /* A radio button which is switched off, because another one of its group was selected, does nothing */
        if (CR_GTK == 3 || g_object_get_data(G_OBJECT(w), "cr-radio-grouped")) return;
        /* one which is in no group is a check box for GTK 4, and a click switched it off: it stays on, as in AppKit */
        _crb_check_set_on(w, YES, YES, NO);
    }
    [(__bridge NSButton *)user_data _peerClicked];
}

/* In GTK4, gtk_check_button_set_label() uses a private non-wrapping label that gtk_check_button_get_child()
   does not expose. Install our own wrapping GtkLabel as the child so long checkbox titles wrap instead of
   forcing their container wider. Lines break between words only, never inside of one. */
static void _cr_check_set_title(GtkWidget *cb, const char *cstr) {
    if (!cb || !GTK_IS_CHECK_BUTTON(cb)) return;
    GtkWidget *child = _cr_gtk_get_child(cb);
    if (!child || !GTK_IS_LABEL(child)) {
        child = gtk_label_new(cstr ? cstr : "");
        _cr_gtk_label_set_wrap(child, TRUE, PANGO_WRAP_WORD);
        gtk_label_set_xalign(GTK_LABEL(child), 0.0f);
        _cr_gtk_set_child(cb, child);
    } else {
        gtk_label_set_text(GTK_LABEL(child), cstr ? cstr : "");
    }
}

CRViewPeer _crb_button_create(void *view) {
    GtkWidget *btn = gtk_button_new_with_label("");
    _cr_gtk_button_ellipsize(btn);
    g_signal_connect(btn, "clicked", G_CALLBACK(_cr_button_clicked_cb), view);
    return btn;
}

CRViewPeer _crb_check_create(void *view, BOOL radio) {
    GtkWidget *cb = radio ? _cr_gtk_radio_new() : gtk_check_button_new();
    if (radio) g_object_set_data(G_OBJECT(cb), "cr-is-radio", GINT_TO_POINTER(1));
    _cr_check_set_title(cb, "");
    /* (a radio button of GTK 3 which is on already is clicked, but not toggled: a click has an action there too, as in
       AppKit) */
    g_signal_connect(cb, CR_GTK == 3 && radio ? "clicked" : "toggled", G_CALLBACK(_cr_button_clicked_cb), view);
    return cb;
}

void _crb_button_perform_click(CRViewPeer peer) {
    GtkWidget *w = peer;
    if (!w || !gtk_widget_is_sensitive(w)) return;
    /* GTK activates a button with a 250 ms timeout (to show it pressed), and returns at once: AppKit's click has
       been performed when performClick: returns */
    if (GTK_IS_BUTTON(w)) {
        g_signal_emit_by_name(w, "clicked");
        return;
    }
    if (g_object_get_data(G_OBJECT(w), "cr-is-radio") && _cr_gtk_check_get_active(w)) {
        /* (GTK 4 does nothing for one of a group which is on; AppKit sends the action) */
        void *view = g_object_get_data(G_OBJECT(w), "cr-nsview");
        if (view) [(__bridge NSButton *)view _peerClicked];
        return;
    }
    gtk_widget_activate(w);
}

void _crb_button_set_label(CRViewPeer peer, NSString *label) {
    gtk_button_set_label(GTK_BUTTON(peer), [label UTF8String]);
    _cr_gtk_button_ellipsize(peer);
}

/* --- The padding of a button with only a picture ---
   GTK takes the padding from the width first: in a button which is too narrow for both, the picture would be cut off, or
   be scaled down to a dot. AppKit shows the picture in what the bezel leaves. The picture is in the middle, so the padding
   shows only in how wide the button wants to be: such a button has none in the style sheet (gtk/CRApp.m), and it is added
   here to what the layout measures. */

void _cr_button_measured(GtkWidget *widget, int *minimum, int *natural) {
    if (!GTK_IS_BUTTON(widget) || !_cr_gtk_has_class(widget, "cr-image-only") ||
        _cr_gtk_has_class(widget, "cr-borderless") || _cr_gtk_has_class(widget, "cr-circular")) return;
    GtkWidget *picture = _cr_gtk_get_child(widget);
    if (!picture) return;
    int least = 0, wanted = 0;
    _cr_gtk_measure(picture, GTK_ORIENTATION_HORIZONTAL, -1, &least, &wanted);
    GtkBorder border;
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
#if CR_GTK == 3
    gtk_style_context_get_border(gtk_widget_get_style_context(widget), gtk_widget_get_state_flags(widget), &border);
#else
    gtk_style_context_get_border(gtk_widget_get_style_context(widget), &border);
#endif
    G_GNUC_END_IGNORE_DEPRECATIONS
    int around = border.left + border.right + 2 * CR_PICTURE_BUTTON_PADDING;
    /* (at least: the program may have asked for more) */
    if (minimum) *minimum = MAX(*minimum, MAX(least, CR_PICTURE_BUTTON_MIN_WIDTH) + around);
    if (natural) *natural = MAX(*natural, MAX(wanted, CR_PICTURE_BUTTON_MIN_WIDTH) + around);
}

/* GTK's "circular" style */
void _crb_button_set_circular(CRViewPeer peer, BOOL circular) {
    if (circular) {
        _cr_gtk_add_class(peer, "circular");
        _cr_gtk_add_class(peer, "cr-circular");
    } else {
        _cr_gtk_remove_class(peer, "circular");
        _cr_gtk_remove_class(peer, "cr-circular");
    }
}

void _crb_button_set_framed(CRViewPeer peer, BOOL framed) {
    _cr_gtk_button_set_framed(peer, framed ? TRUE : FALSE);
    if (framed) _cr_gtk_remove_class(peer, "cr-borderless");
    else _cr_gtk_add_class(peer, "cr-borderless");
}

void _crb_button_set_picture_mark(CRViewPeer peer) {
    _crb_button_set_framed(peer, NO);
    _cr_gtk_add_class(peer, "cr-picture-mark");
}

/* The look of a toggle button which is on: themes draw every button in this state like a pressed one */
void _crb_button_set_on(CRViewPeer peer, BOOL on) {
    if (on) gtk_widget_set_state_flags(peer, GTK_STATE_FLAG_CHECKED, FALSE);
    else gtk_widget_unset_state_flags(peer, GTK_STATE_FLAG_CHECKED);
}

void _crb_button_set_default(CRViewPeer peer, BOOL isDefault) {
    if (isDefault) _cr_gtk_add_class(peer, "suggested-action");
    else _cr_gtk_remove_class(peer, "suggested-action");
}

void _crb_button_set_content(CRViewPeer peer, NSImage *image, NSString *title) {
    GtkWidget *icon = image ? _cr_image_widget_for_nsimage(image, 0) : NULL;
    if (icon && title.length == 0) _cr_gtk_add_class(peer, "cr-image-only");
    else _cr_gtk_remove_class(peer, "cr-image-only");
    if (!icon && _cr_gtk_has_class(peer, "cr-picture-mark")) {
        /* a check box whose picture was removed: the title begins at the leading edge */
        GtkWidget *text = gtk_label_new(title ? [title UTF8String] : "");
        gtk_label_set_xalign(GTK_LABEL(text), 0.0f);
        gtk_label_set_ellipsize(GTK_LABEL(text), PANGO_ELLIPSIZE_END);
        _cr_gtk_set_child(peer, text);
        return;
    }
    if (!icon) {
        gtk_button_set_label(GTK_BUTTON(peer), title ? [title UTF8String] : "");
        _cr_gtk_button_ellipsize(peer);
        return;
    }
    if (title.length == 0) {
        _cr_gtk_set_child(peer, icon);
        return;
    }
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4);
    _cr_gtk_box_append(box, icon);
    GtkWidget *text = gtk_label_new([title UTF8String]);
    gtk_label_set_ellipsize(GTK_LABEL(text), PANGO_ELLIPSIZE_END);
    _cr_gtk_box_append(box, text);
    _cr_gtk_set_child(peer, box);
}

void _crb_check_set_title(CRViewPeer peer, NSString *title, BOOL shown) {
    const char *text = title ? [title UTF8String] : "";
    if (shown) _cr_check_set_title(peer, text);
    else _cr_gtk_set_child(peer, NULL); /* (an empty label would still have the gap beside the mark) */
    _cr_gtk_set_accessible_name(peer, text);
}

void _crb_button_set_highlighted(CRViewPeer peer, BOOL highlighted) {
    if (highlighted) gtk_widget_set_state_flags(peer, GTK_STATE_FLAG_ACTIVE, FALSE);
    else gtk_widget_unset_state_flags(peer, GTK_STATE_FLAG_ACTIVE);
}

BOOL _crb_check_is_on(CRViewPeer peer) {
    return _cr_gtk_check_get_active(peer) ? YES : NO;
}

void _crb_check_set_on(CRViewPeer peer, BOOL radio, BOOL on, BOOL notify) {
    if (!notify) {
        g_signal_handlers_block_matched(peer, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (gpointer)_cr_button_clicked_cb, NULL);
    }
    if (radio) _cr_gtk_radio_set_active(peer, on);
    else _cr_gtk_check_set_active(peer, on);
    g_object_set_data(G_OBJECT(peer), "cr-was-on", GINT_TO_POINTER(on ? 1 : 0));
    if (!notify) {
        g_signal_handlers_unblock_matched(peer, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (gpointer)_cr_button_clicked_cb, NULL);
    }
}

void _crb_check_set_mixed(CRViewPeer peer, BOOL mixed) {
#if CR_GTK == 3
    gtk_toggle_button_set_inconsistent(GTK_TOGGLE_BUTTON(peer), mixed);
#else
    gtk_check_button_set_inconsistent(GTK_CHECK_BUTTON(peer), mixed);
#endif
}

void _crb_radio_join(CRViewPeer peer, CRViewPeer leader) {
    /* joining a group switches the button on again if it was on, which is not a click */
    g_signal_handlers_block_matched(peer, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (gpointer)_cr_button_clicked_cb, NULL);
    _cr_gtk_radio_join(peer, leader);
    /* (GTK 4 does not tell whether a button is in a group) */
    g_object_set_data(G_OBJECT(peer), "cr-radio-grouped", GINT_TO_POINTER(leader ? 1 : 0));
    if (leader) g_object_set_data(G_OBJECT(leader), "cr-radio-grouped", GINT_TO_POINTER(1));
    g_signal_handlers_unblock_matched(peer, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (gpointer)_cr_button_clicked_cb, NULL);
}

#if CR_GTK == 3
/* (after GTK's own handling of the click, which leaves a radio button on that is on) */
static void _cr_radio_toggles_clicked_cb(GtkWidget *w, gpointer user_data) {
    BOOL on = _cr_gtk_check_get_active(w);
    BOOL again = on && g_object_get_data(G_OBJECT(w), "cr-was-on");
    g_object_set_data(G_OBJECT(w), "cr-was-on", GINT_TO_POINTER(on && !again ? 1 : 0));
    if (!again) return;
    _cr_gtk_radio_set_active(w, FALSE);
    [(__bridge NSButton *)user_data _peerClicked];
}
#endif

void _crb_radio_set_toggles(CRViewPeer peer) {
#if CR_GTK == 3
    void *view = g_object_get_data(G_OBJECT(peer), "cr-nsview");
    /* it is told of the clicks which switch it on by "toggled", of the others by the callback above */
    g_signal_handlers_disconnect_matched(peer, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (gpointer)_cr_button_clicked_cb, NULL);
    g_signal_connect(peer, "toggled", G_CALLBACK(_cr_button_clicked_cb), view);
    g_signal_connect(peer, "clicked", G_CALLBACK(_cr_radio_toggles_clicked_cb), view);
#else
    /* a check button which is in no group does that (and has the square look: GTK 4 draws a round one only in a group) */
    g_object_set_data(G_OBJECT(peer), "cr-is-radio", NULL);
#endif
}

/* --- Popup button: a GtkDropDown on GTK 4; on GTK 3 a GtkComboBoxText (its list is a GtkMenu, opened by click or keys,
   closed by Escape or a choice; it sizes itself to the longest item). The solver gets its baseline from
   _cr_popup_list_baseline (_cr_gtk.h), as the combo box reports none. --- */

#if CR_GTK == 4
static void _cr_dropdown_selected_cb(GObject *obj, GParamSpec *pspec, gpointer user_data) {
    (void)obj; (void)pspec;
    [(__bridge NSPopUpButton *)user_data _peerSelectionChanged];
}

static void _cr_dropdown_btn_setup(GtkSignalListItemFactory *f, GtkListItem *item, gpointer ud) {
    (void)f; (void)ud;
    GtkWidget *lbl = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
    gtk_label_set_ellipsize(GTK_LABEL(lbl), PANGO_ELLIPSIZE_END);
    gtk_label_set_single_line_mode(GTK_LABEL(lbl), TRUE); /* as high as the font, whatever script the title is in */
    gtk_widget_add_css_class(lbl, "cr-popup-title"); /* (CRApp.m) */
    gtk_widget_set_hexpand(lbl, TRUE);
    gtk_list_item_set_child(item, lbl);
}

static void _cr_dropdown_list_setup(GtkSignalListItemFactory *f, GtkListItem *item, gpointer ud) {
    (void)f; (void)ud;
    GtkWidget *lbl = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
    gtk_list_item_set_child(item, lbl);
}

static void _cr_dropdown_item_bind(GtkSignalListItemFactory *f, GtkListItem *item, gpointer ud) {
    (void)f; (void)ud;
    GtkWidget *lbl = gtk_list_item_get_child(item);
    GtkStringObject *so = GTK_STRING_OBJECT(gtk_list_item_get_item(item));
    if (GTK_IS_LABEL(lbl) && so) {
        gtk_label_set_text(GTK_LABEL(lbl), gtk_string_object_get_string(so));
    }
}

static GtkStringList *_cr_dropdown_strings(CRViewPeer peer) {
    return GTK_STRING_LIST(gtk_drop_down_get_model(GTK_DROP_DOWN(peer)));
}

CRViewPeer _crb_popup_create(void *view) {
    GtkStringList *strings = gtk_string_list_new(NULL);
    GtkWidget *dd = gtk_drop_down_new(G_LIST_MODEL(strings), NULL);
    GtkListItemFactory *btnFactory = gtk_signal_list_item_factory_new();
    g_signal_connect(btnFactory, "setup", G_CALLBACK(_cr_dropdown_btn_setup), NULL);
    g_signal_connect(btnFactory, "bind", G_CALLBACK(_cr_dropdown_item_bind), NULL);
    gtk_drop_down_set_factory(GTK_DROP_DOWN(dd), btnFactory);
    g_object_unref(btnFactory);
    GtkListItemFactory *listFactory = gtk_signal_list_item_factory_new();
    g_signal_connect(listFactory, "setup", G_CALLBACK(_cr_dropdown_list_setup), NULL);
    g_signal_connect(listFactory, "bind", G_CALLBACK(_cr_dropdown_item_bind), NULL);
    gtk_drop_down_set_list_factory(GTK_DROP_DOWN(dd), listFactory);
    g_object_unref(listFactory);
    g_signal_connect(dd, "notify::selected", G_CALLBACK(_cr_dropdown_selected_cb), view);
    return dd;
}

NSInteger _crb_popup_selected(CRViewPeer peer) {
    guint idx = gtk_drop_down_get_selected(GTK_DROP_DOWN(peer));
    return idx == GTK_INVALID_LIST_POSITION ? -1 : (NSInteger)idx;
}

void _crb_popup_add(CRViewPeer peer, NSString *title, BOOL first) {
    (void)first; /* a GtkDropDown selects its first item by itself */
    gtk_string_list_append(_cr_dropdown_strings(peer), [title UTF8String]);
}

void _crb_popup_remove_all(CRViewPeer peer, NSUInteger count) {
    gtk_string_list_splice(_cr_dropdown_strings(peer), 0, (guint)count, NULL);
}

void _crb_popup_select(CRViewPeer peer, NSInteger index) {
    gtk_drop_down_set_selected(GTK_DROP_DOWN(peer), (guint)index);
}
#else
/* The renderer of the titles. GtkCellRendererText centres its line in a cell which is higher than it, but puts it at the
   top of a lower one: in a button which is lower than its natural height the title would hang down. Here such a cell is
   widened on both sides, so that the line stays in the middle of the button. */
typedef GtkCellRendererText _CRPopUpTitleRenderer;
typedef GtkCellRendererTextClass _CRPopUpTitleRendererClass;
static GType _cr_popup_title_renderer_get_type(void);
G_DEFINE_TYPE(_CRPopUpTitleRenderer, _cr_popup_title_renderer, GTK_TYPE_CELL_RENDERER_TEXT)

static void _cr_popup_title_render(GtkCellRenderer *cell, cairo_t *cr, GtkWidget *widget, const GdkRectangle *background,
                                   const GdkRectangle *area, GtkCellRendererState flags) {
    GdkRectangle centred = *area;
    int height = -1;
    gtk_cell_renderer_get_fixed_size(cell, NULL, &height); /* (the line and the padding, see _cr_combo_style_cb) */
    if (height > centred.height) {
        centred.y -= (height - centred.height + 1) / 2; /* (an odd pixel as a label rounds it) */
        centred.height = height;
    }
    GTK_CELL_RENDERER_CLASS(_cr_popup_title_renderer_parent_class)
        ->render(cell, cr, widget, background, &centred, flags);
}

static void _cr_popup_title_renderer_class_init(_CRPopUpTitleRendererClass *klass) {
    GTK_CELL_RENDERER_CLASS(klass)->render = _cr_popup_title_render;
}

static void _cr_popup_title_renderer_init(_CRPopUpTitleRenderer *renderer) { (void)renderer; }

static void _cr_combo_changed_cb(GtkComboBox *combo, gpointer user_data) {
    (void)combo;
    [(__bridge NSPopUpButton *)user_data _peerSelectionChanged];
}

/* The titles are one line of the button's font high. GTK takes the highest of all items: a single one in a script which
   another, taller font shows would make the button higher than the others. */
static void _cr_combo_style_cb(GtkWidget *combo, gpointer user_data) {
    (void)user_data;
    PangoLayout *layout = gtk_widget_create_pango_layout(combo, "x");
    int line = 0;
    pango_layout_get_pixel_size(layout, NULL, &line);
    g_object_unref(layout);
    GList *renderers = gtk_cell_layout_get_cells(GTK_CELL_LAYOUT(combo));
    for (GList *r = renderers; r; r = r->next) {
        if (!GTK_IS_CELL_RENDERER_TEXT(r->data)) continue;
        int padding = 0, height = 0;
        gtk_cell_renderer_get_padding(GTK_CELL_RENDERER(r->data), NULL, &padding);
        gtk_cell_renderer_get_fixed_size(GTK_CELL_RENDERER(r->data), NULL, &height);
        if (height != line + 2 * padding) g_object_set(r->data, "height", line + 2 * padding, NULL);
    }
    g_list_free(renderers);
}

/* The toggle button in the combo box: it is down while the list is open */
static void _cr_combo_find_button_cb(GtkWidget *child, gpointer data) {
    GtkWidget **found = data;
    if (*found) return;
    if (GTK_IS_TOGGLE_BUTTON(child)) *found = child;
    else if (GTK_IS_CONTAINER(child)) gtk_container_forall(GTK_CONTAINER(child), _cr_combo_find_button_cb, data);
}

static guint g_comboPressButton; /* the button which is pressed on the combo box, 0: a key opens its list */

/* "popup": the list opens, by a key, the program or the toggle button. (Runs before GTK shows its own.) */
static void _cr_combo_popup_cb(GtkComboBox *combo, gpointer user_data) {
    NSPopUpButton *view = (__bridge NSPopUpButton *)user_data;
    guint button = g_comboPressButton;
    g_comboPressButton = 0;
    g_object_ref(combo);
    if ([view _showModernMenu:button]) {
        g_signal_stop_emission_by_name(combo, "popup");
        GtkWidget *toggle = NULL;
        gtk_container_forall(GTK_CONTAINER(combo), _cr_combo_find_button_cb, &toggle);
        if (toggle) gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(toggle), FALSE);
    }
    g_object_unref(combo);
}

BOOL _cr_combo_open_modern_menu(GtkWidget *combo, unsigned button) {
    if (!_CRModernMenusInUse() || !gtk_widget_get_mapped(combo)) return NO;
    GtkWidget *toggle = NULL;
    gtk_container_forall(GTK_CONTAINER(combo), _cr_combo_find_button_cb, &toggle);
    if (!toggle || gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(toggle))) return NO;
    /* what GTK does with a press */
    if (gtk_widget_get_focus_on_click(combo) && !gtk_widget_has_focus(toggle)) gtk_widget_grab_focus(toggle);
    g_comboPressButton = button;
    gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(toggle), TRUE); /* (which opens the list) */
    g_comboPressButton = 0;
    return YES;
}

CRViewPeer _crb_popup_create(void *view) {
    GtkWidget *combo = gtk_combo_box_text_new();
    /* (in place of the renderer of GtkComboBoxText, which shows the same column) */
    GtkCellRenderer *renderer = g_object_new(_cr_popup_title_renderer_get_type(), NULL);
    /* a title which does not fit ends with an ellipsis (the list of the menu is not made narrower than its items) */
    g_object_set(renderer, "ellipsize", PANGO_ELLIPSIZE_END, NULL);
    gtk_cell_layout_clear(GTK_CELL_LAYOUT(combo));
    gtk_cell_layout_pack_start(GTK_CELL_LAYOUT(combo), renderer, TRUE);
    gtk_cell_layout_add_attribute(GTK_CELL_LAYOUT(combo), renderer, "text", 0);
    _cr_combo_style_cb(combo, NULL);
    g_signal_connect(combo, "style-updated", G_CALLBACK(_cr_combo_style_cb), NULL);
    g_signal_connect(combo, "changed", G_CALLBACK(_cr_combo_changed_cb), view);
    g_signal_connect(combo, "popup", G_CALLBACK(_cr_combo_popup_cb), view);
    return combo;
}

NSInteger _crb_popup_selected(CRViewPeer peer) {
    return (NSInteger)gtk_combo_box_get_active(GTK_COMBO_BOX(peer)); /* -1 for none */
}

void _crb_popup_add(CRViewPeer peer, NSString *title, BOOL first) {
    gtk_combo_box_text_append_text(GTK_COMBO_BOX_TEXT(peer), [title UTF8String]);
    /* a GtkDropDown selects its first item by itself, a combo box does not */
    if (first) gtk_combo_box_set_active(GTK_COMBO_BOX(peer), 0);
}

void _crb_popup_remove_all(CRViewPeer peer, NSUInteger count) {
    (void)count;
    gtk_combo_box_text_remove_all(GTK_COMBO_BOX_TEXT(peer));
}

void _crb_popup_select(CRViewPeer peer, NSInteger index) {
    gtk_combo_box_set_active(GTK_COMBO_BOX(peer), (gint)index);
}
#endif

/* --- Slider --- */

static void _cr_slider_value_changed_cb(GtkRange *range, gpointer user_data) {
    (void)range;
    [(__bridge NSSlider *)user_data _peerValueChanged];
}

/* A GtkScale changes its value on scroll by itself, an AppKit slider does not. This controller runs first
   and takes the scroll events away from the scale; they go to scrollWheel:, so a subclass
   that implements scrolling still gets them, with AppKit's sign (positive Y is up). */
static gboolean _cr_slider_scroll_cb(GtkEventControllerScroll *ctrl, double dx, double dy, gpointer user_data) {
    (void)ctrl;
    NSSlider *slider = (__bridge NSSlider *)user_data;
    [slider scrollWheel:_CRMakeScrollEvent(dx, dy)];
    return TRUE;
}

#if CR_GTK == 3
/* A GtkRange takes the focus when it is pressed, whatever its focus-on-click says. (Runs before GTK does it.) */
static void _cr_slider_grab_focus_cb(GtkWidget *widget, gpointer user_data) {
    (void)user_data;
    GdkEvent *event = gtk_get_current_event();
    if (!event) return;
    BOOL pressed = event->type == GDK_BUTTON_PRESS && gtk_get_event_widget(event) == widget;
    gdk_event_free(event);
    if (pressed && !gtk_widget_get_focus_on_click(widget)) g_signal_stop_emission_by_name(widget, "grab-focus");
}
#endif

CRViewPeer _crb_slider_create(void *view) {
    GtkWidget *scale = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, 0.0, 100.0, 1.0);
    gtk_scale_set_draw_value(GTK_SCALE(scale), FALSE);
    gtk_widget_set_hexpand(scale, TRUE);
    GtkEventController *scroll = _cr_gtk_add_scroll(scale, GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES, GTK_PHASE_CAPTURE);
    g_signal_connect(scroll, "scroll", G_CALLBACK(_cr_slider_scroll_cb), view);
    g_signal_connect(scale, "value-changed", G_CALLBACK(_cr_slider_value_changed_cb), view);
#if CR_GTK == 3
    g_signal_connect(scale, "grab-focus", G_CALLBACK(_cr_slider_grab_focus_cb), NULL);
#endif
    return scale;
}

/* (the sizes are in the style sheet, CRApp.m) */
void _crb_slider_set_thickness(CRViewPeer peer, int thickness) {
    _cr_gtk_remove_class(peer, "cr-slider-14");
    _cr_gtk_remove_class(peer, "cr-slider-12");
    if (thickness < 16) _cr_gtk_add_class(peer, thickness < 14 ? "cr-slider-12" : "cr-slider-14");
}

/* A vertical slider has its maximum at the top (a GtkScale's minimum is at the top, so it is inverted) */
void _crb_slider_set_vertical(CRViewPeer peer, BOOL vertical) {
    gtk_orientable_set_orientation(GTK_ORIENTABLE(peer),
                                   vertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL);
    gtk_range_set_inverted(GTK_RANGE(peer), vertical ? TRUE : FALSE);
    gtk_widget_set_hexpand(peer, vertical ? FALSE : TRUE);
    gtk_widget_set_vexpand(peer, vertical ? TRUE : FALSE);
    gtk_widget_queue_resize(peer);
}

static void _cr_slider_block(CRViewPeer peer, BOOL block) {
    if (block) {
        g_signal_handlers_block_matched(peer, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (gpointer)_cr_slider_value_changed_cb,
                                        NULL);
    } else {
        g_signal_handlers_unblock_matched(peer, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (gpointer)_cr_slider_value_changed_cb,
                                          NULL);
    }
}

void _crb_slider_set_range(CRViewPeer peer, double low, double high, double value) {
    _cr_slider_block(peer, YES);
    gtk_range_set_range(GTK_RANGE(peer), low, high);
    double step = _CRSliderStep(low, high);
    gtk_range_set_increments(GTK_RANGE(peer), step, MAX(step, (high - low) / 10)); /* the arrow keys, Page Up and Down */
    gtk_range_set_value(GTK_RANGE(peer), value);
    _cr_slider_block(peer, NO);
}

void _crb_slider_set_value(CRViewPeer peer, double value) {
    _cr_slider_block(peer, YES);
    gtk_range_set_value(GTK_RANGE(peer), value);
    _cr_slider_block(peer, NO);
}

double _crb_slider_value(CRViewPeer peer) {
    return gtk_range_get_value(GTK_RANGE(peer));
}

/* --- Progress indicator --- */

/* The peer is a box around the widget of the look, which is made when it is first needed: a GtkProgressBar, a GtkSpinner
   or a drawing area for the ring, which GTK has no widget for. (GTK 4 turns the whole spinner with a CSS transform, and
   with it every point which is converted from or to it: the box stands still.) */
typedef struct {
    GtkWidget *peer;
    GtkWidget *bar, *spinner, *ring; /* NULL: not made yet */
    CRProgressLook look;
    double fraction; /* what is painted */
    BOOL shown, running;
    guint pulse; /* the timer which moves the block of the busy bar */
} _CRProgress;

enum { kPulseInterval = 100 }; /* ms; GTK moves the block evenly from one pulse to the next */

static gboolean _cr_progress_pulse(gpointer data) {
    gtk_progress_bar_pulse(GTK_PROGRESS_BAR(((_CRProgress *)data)->bar));
    return G_SOURCE_CONTINUE;
}

/* The block moves only while the bar can be seen */
static void _cr_progress_sync_pulse(_CRProgress *p) {
    BOOL wanted = p->look == CRProgressLookBusyBar && p->running && p->shown && gtk_widget_get_mapped(p->peer);
    if (wanted == (p->pulse != 0)) return;
    if (wanted) {
        _cr_progress_pulse(p);
        p->pulse = g_timeout_add(kPulseInterval, _cr_progress_pulse, p);
    } else {
        g_source_remove(p->pulse);
        p->pulse = 0;
        /* (also ends GTK's own animation, which would go on without pulses) */
        gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(p->bar), 0);
    }
}

static void _cr_progress_mapped_cb(GtkWidget *peer, gpointer data) {
    (void)peer;
    _cr_progress_sync_pulse(data);
}

static void _cr_progress_free(gpointer data) {
    _CRProgress *p = data;
    if (p->pulse) g_source_remove(p->pulse);
    g_free(p);
}

static void _cr_ring_draw(GtkDrawingArea *area, cairo_t *cr, int width, int height, gpointer data) {
    (void)area;
    const _CRProgress *p = data;
    const CRTheme *theme = _crb_theme();
    double side = MIN(width, height), line = MAX(side / 8, 2), radius = (side - line) / 2;
    if (radius <= 0) return;
    cairo_set_line_width(cr, line);
    cairo_arc(cr, width / 2.0, height / 2.0, radius, 0, 2 * G_PI);
    cairo_set_source_rgba(cr, theme->windowForeground.r, theme->windowForeground.g, theme->windowForeground.b, 0.15);
    cairo_stroke(cr);
    if (p->fraction <= 0) return;
    cairo_arc(cr, width / 2.0, height / 2.0, radius, -G_PI_2, -G_PI_2 + 2 * G_PI * p->fraction);
    cairo_set_source_rgb(cr, theme->accentBackground.r, theme->accentBackground.g, theme->accentBackground.b);
    cairo_stroke(cr);
}

static GtkWidget *_cr_progress_widget(_CRProgress *p, CRProgressLook look) {
    GtkWidget **place = look == CRProgressLookSpinner ? &p->spinner : look == CRProgressLookRing ? &p->ring : &p->bar;
    if (*place) return *place;
    GtkWidget *w;
    if (look == CRProgressLookSpinner) {
        w = gtk_spinner_new();
    } else if (look == CRProgressLookRing) {
        w = gtk_drawing_area_new();
        _cr_gtk_drawing_area_set_draw(w, _cr_ring_draw, p);
    } else {
        w = gtk_progress_bar_new();
        gtk_widget_set_valign(w, GTK_ALIGN_CENTER); /* (as thick as the theme draws it) */
    }
    gtk_widget_set_hexpand(w, TRUE);
    gtk_widget_set_vexpand(w, TRUE);
    _cr_gtk_box_append(p->peer, w);
    *place = w;
    return w;
}

CRViewPeer _crb_progress_create(void) {
    _CRProgress *p = g_new0(_CRProgress, 1);
    p->peer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    p->look = CRProgressLookBar;
    p->shown = YES;
    _cr_gtk_add_class(p->peer, "cr-progress");
    _cr_progress_widget(p, p->look);
    /* (what is in the box expands, not the box in what it is in) */
    gtk_widget_set_hexpand(p->peer, FALSE);
    gtk_widget_set_vexpand(p->peer, FALSE);
    g_object_set_data_full(G_OBJECT(p->peer), "cr-progress", p, _cr_progress_free);
    g_signal_connect(p->peer, "map", G_CALLBACK(_cr_progress_mapped_cb), p);
    g_signal_connect(p->peer, "unmap", G_CALLBACK(_cr_progress_mapped_cb), p);
    return p->peer;
}

/* Whether another fraction is another picture: a long job sets the value far more often than the bar grows by a pixel */
static BOOL _cr_progress_moves(const _CRProgress *p, double part) {
    if (part == p->fraction) return NO;
    if (part <= 0 || part >= 1) return YES;
    int width, height;
    _crb_view_size(p->peer, &width, &height);
    int length = p->look == CRProgressLookRing ? 4 * MIN(width, height) : width;
    if (length <= 1) return YES; /* (it has no place yet) */
    length *= gtk_widget_get_scale_factor(p->peer);
    return lround(part * length) != lround(p->fraction * length);
}

void _crb_progress_update(CRViewPeer peer, CRProgressLook look, double fraction, BOOL shown, BOOL running) {
    _CRProgress *p = g_object_get_data(G_OBJECT(peer), "cr-progress");
    BOOL changed = look != p->look;
    BOOL moved = changed || _cr_progress_moves(p, fraction);
    if (!moved && shown == p->shown && running == p->running) return;
    GtkWidget *widget = _cr_progress_widget(p, look);
    p->look = look;
    p->shown = shown;
    p->running = running;
    if (moved) p->fraction = fraction;
    GtkWidget *all[] = { p->bar, p->spinner, p->ring };
    for (int i = 0; i < 3; i++) {
        if (all[i]) _cr_gtk_set_visible(all[i], all[i] == widget && shown);
    }
    _cr_progress_sync_pulse(p);
    if (p->spinner) {
        if (look == CRProgressLookSpinner && running) gtk_spinner_start(GTK_SPINNER(p->spinner));
        else gtk_spinner_stop(GTK_SPINNER(p->spinner));
    }
    if (look == CRProgressLookBar && moved) gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(widget), fraction);
    if (look == CRProgressLookBusyBar && changed && !p->pulse) gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(widget), 0);
    if (look == CRProgressLookRing && moved) gtk_widget_queue_draw(widget);
}

BOOL _crb_progress_animates(CRViewPeer peer) {
    _CRProgress *p = g_object_get_data(G_OBJECT(peer), "cr-progress");
    if (p->pulse) return YES;
    gboolean spins = FALSE;
    if (p->spinner) g_object_get(p->spinner, CR_GTK == 3 ? "active" : "spinning", &spins, NULL);
    return spins && gtk_widget_get_mapped(p->spinner);
}

/* --- Box --- */

CRViewPeer _crb_separator_create(void) {
    return gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
}

NSString *_crb_view_kind_name(CRViewPeer peer) {
    return [NSString stringWithUTF8String:G_OBJECT_TYPE_NAME(peer)];
}

void _crb_box_replace_peer(CRViewPeer oldPeer, CRViewPeer newPeer, NSView *view, CRViewPeer parent, BOOL hidden,
                           int width, int height) {
    GtkWidget *old = oldPeer;
    GtkWidget *neu = newPeer;
    g_object_ref_sink(neu);
    g_object_set_data(G_OBJECT(neu), "cr-nsview", (__bridge void *)view);
    gtk_widget_set_name(neu, class_getName(object_getClass(view)));
    if (hidden) _cr_gtk_set_visible(neu, FALSE);
    if (width > 0 || height > 0) gtk_widget_set_size_request(neu, width, height);
    if (parent) {
        _cr_gtk_unparent(old);
        _cr_view_widget_add(parent, neu);
    }
    if (_cr_view_widget_is_view(old)) ((_CRAutoLayoutGtkWidget *)old)->objc_container = NULL;
    _CRDisconnectWidgetSignals(old, (__bridge void *)view);
    g_object_set_data(G_OBJECT(old), "cr-nsview", NULL);
    g_object_unref(old);
}

/* --- Image view --- */

static void _cr_imageview_draw_func(GtkDrawingArea *area, cairo_t *cr, int viewW, int viewH, gpointer user_data) {
    (void)area;
#if CR_GTK == 4
    NSWindow *window = ((__bridge NSImageView *)user_data).window;
    if (window) _cr_cg_set_device_scale(cr, window.backingScaleFactor);
#endif
    [(__bridge NSImageView *)user_data _drawInContext:cr width:viewW height:viewH];
}

CRViewPeer _crb_image_view_create(NSView *view) {
    GtkWidget *area = gtk_drawing_area_new();
    _cr_gtk_drawing_area_set_draw(area, _cr_imageview_draw_func, (__bridge void *)view);
    /* A plain drawing area hears of no click: without this a secondary click goes to the enclosing view, and the
       image view's own menu (-menu / -menuForEvent:) never shows. A view without a menu hands the event on to its
       superview, as in AppKit. */
    _CRViewForwardSecondaryClicks(view, area);
    return area;
}
