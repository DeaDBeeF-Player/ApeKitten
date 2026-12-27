/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The text view on GTK (GtkTextView, backend/_crb_textview.h).
 *
 * The text keeps its attributes as tags of the buffer (font, colour, alignment of a paragraph). What the view says of
 * all its text (font, colour, background) is a style rule of the widget, which a tag overrides; a font or colour set
 * on the view after text was put in also replaces the font or colour of that text, as in AppKit (an override tag over
 * the text there is). The indexes of the shared code are those of the string (UTF-16 units: an emoji is two), those of
 * the buffer count characters (code points: an emoji is one); _cr_text_index_of and _cr_text_offset_of convert. */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_textview.h"
#import "../backend/_crb_text.h"
#import "../backend/_crb_theme.h"

#define CR_TEXT_OVERRIDE_FONT "cr-override-font"
#define CR_TEXT_OVERRIDE_COLOR "cr-override-color"

/* --- Indexes --- */

/* The index (in UTF-16 units, as NSString counts) of the character at `offset` (characters, code points) of the
   buffer */
static NSUInteger _cr_text_index_of(GtkTextBuffer *buf, int offset) {
    if (offset <= 0) return 0;
    GtkTextIter start, at;
    gtk_text_buffer_get_start_iter(buf, &start);
    gtk_text_buffer_get_iter_at_offset(buf, &at, offset);
    gchar *text = gtk_text_buffer_get_text(buf, &start, &at, FALSE);
    NSUInteger units = 0;
    for (const gchar *p = text; *p; p = g_utf8_next_char(p)) units += g_utf8_get_char(p) > 0xFFFF ? 2 : 1;
    g_free(text);
    return units;
}

/* The offset in characters of the buffer of the index in UTF-16 units; one in the middle of a surrogate pair is
   after it */
static int _cr_text_offset_of(GtkTextBuffer *buf, NSUInteger index) {
    GtkTextIter start, end;
    gtk_text_buffer_get_bounds(buf, &start, &end);
    gchar *text = gtk_text_buffer_get_text(buf, &start, &end, FALSE);
    NSUInteger at = 0;
    int offset = 0;
    for (const gchar *p = text; *p && at < index; p = g_utf8_next_char(p)) {
        at += g_utf8_get_char(p) > 0xFFFF ? 2 : 1;
        offset++;
    }
    g_free(text);
    return offset;
}

/* --- Tags --- */

static PangoFontDescription *_cr_text_font_desc(NSFont *font) {
    PangoFontDescription *desc = pango_font_description_new();
    NSString *family = font.fontName ?: _CRSystemFontFamily();
    pango_font_description_set_family(desc, [family UTF8String]);
    pango_font_description_set_absolute_size(desc, font.pointSize * PANGO_SCALE);
    if (font.isBold) pango_font_description_set_weight(desc, PANGO_WEIGHT_BOLD);
    if (font.isItalic) pango_font_description_set_style(desc, PANGO_STYLE_ITALIC);
    return desc;
}

static GtkJustification _cr_text_justification(NSParagraphStyle *style) {
    switch (style.alignment) {
        case NSTextAlignmentCenter: return GTK_JUSTIFY_CENTER;
        case NSTextAlignmentRight: return GTK_JUSTIFY_RIGHT;
        default: return GTK_JUSTIFY_LEFT;
    }
}

static void _cr_release_color(gpointer color) {
    (void)CFBridgingRelease(color);
}

/* A tag or a widget keeps the semantic colour it shows, for a change of the theme (_cr_text_views_theme_changed) */
static void _cr_text_keep_color(gpointer object, const char *key, NSColor *color) {
    if (_CRColorIsDynamic(color)) g_object_set_data_full(G_OBJECT(object), key, (gpointer)CFBridgingRetain(color), _cr_release_color);
    else g_object_set_data(G_OBJECT(object), key, NULL);
}

static NSColor *_cr_text_kept_color(gpointer object, const char *key) {
    return (__bridge NSColor *)g_object_get_data(G_OBJECT(object), key);
}

#define CR_TEXT_KEPT_TAG_COLOR "cr-kept-tag-color"

static void _cr_text_tag_set_color(GtkTextTag *tag, NSColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    GdkRGBA rgba = { (float)r, (float)g, (float)b, (float)a };
    g_object_set(tag, "foreground-rgba", &rgba, NULL);
}

/* The tag for a set of text attributes (font, colour, alignment), made once; NULL for none. A semantic colour has tags
   of its own, as its numbers change. */
static GtkTextTag *_cr_text_tag_for(GtkTextBuffer *buf, NSDictionary *attrs) {
    NSFont *font = attrs[NSFontAttributeName];
    NSColor *color = attrs[NSForegroundColorAttributeName];
    NSParagraphStyle *style = attrs[NSParagraphStyleAttributeName];
    BOOL aligned = style && style.alignment != NSTextAlignmentLeft && style.alignment != NSTextAlignmentNatural;
    if (!font && !color && !aligned) return NULL;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    BOOL dynamic = _CRColorIsDynamic(color);
    if (color && !dynamic) [color getRed:&r green:&g blue:&b alpha:&a];
    char name[256];
    snprintf(name, sizeof(name), "cr-%s-%g-%d-%d-%.3f-%.3f-%.3f-%.3f-%p", font ? [font.fontName UTF8String] : "",
             font ? (double)font.pointSize : 0.0, font ? (int)_CRFontTraits(font) : 0, aligned ? (int)style.alignment : 0,
             (double)r, (double)g, (double)b, (double)a, dynamic ? (__bridge void *)color : NULL);
    GtkTextTagTable *table = gtk_text_buffer_get_tag_table(buf);
    GtkTextTag *tag = gtk_text_tag_table_lookup(table, name);
    if (tag) return tag;
    tag = gtk_text_buffer_create_tag(buf, name, NULL);
    if (font) {
        PangoFontDescription *desc = _cr_text_font_desc(font);
        g_object_set(tag, "font-desc", desc, NULL);
        pango_font_description_free(desc);
    }
    if (color) {
        _cr_text_tag_set_color(tag, color);
        _cr_text_keep_color(tag, CR_TEXT_KEPT_TAG_COLOR, color);
    }
    if (aligned) g_object_set(tag, "justification", _cr_text_justification(style), NULL);
    return tag;
}

/* The tag which holds a font or colour over all the text there is: made again for each value, on top of the others */
static void _cr_text_override(GtkTextBuffer *buf, const char *name, NSFont *font, NSColor *color) {
    GtkTextTagTable *table = gtk_text_buffer_get_tag_table(buf);
    GtkTextTag *tag = gtk_text_tag_table_lookup(table, name);
    GtkTextIter start, end;
    gtk_text_buffer_get_bounds(buf, &start, &end);
    if (tag) {
        gtk_text_buffer_remove_tag(buf, tag, &start, &end);
        gtk_text_tag_table_remove(table, tag);
    }
    if ((!font && !color) || gtk_text_iter_equal(&start, &end)) return;
    tag = gtk_text_buffer_create_tag(buf, name, NULL);
    if (font) {
        PangoFontDescription *desc = _cr_text_font_desc(font);
        g_object_set(tag, "font-desc", desc, NULL);
        pango_font_description_free(desc);
    }
    if (color) {
        _cr_text_tag_set_color(tag, color);
        _cr_text_keep_color(tag, CR_TEXT_KEPT_TAG_COLOR, color);
    }
    gtk_text_tag_set_priority(tag, gtk_text_tag_table_get_size(table) - 1);
    gtk_text_buffer_get_bounds(buf, &start, &end);
    gtk_text_buffer_apply_tag(buf, tag, &start, &end);
}

/* --- The widget's own style --- */

#define CR_TEXT_KEY_FONT "cr-text-font"
#define CR_TEXT_KEY_COLOR "cr-text-color"
#define CR_TEXT_KEY_BACKGROUND "cr-text-background"

static void _cr_text_set_rule_part(GtkWidget *w, const char *key, NSString *declarations) {
    g_object_set_data_full(G_OBJECT(w), key, declarations ? g_strdup([declarations UTF8String]) : NULL, g_free);
}

static NSString *_cr_text_css_color(NSColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"rgba(%d,%d,%d,%g)", (int)(r * 255 + 0.5), (int)(g * 255 + 0.5),
                                      (int)(b * 255 + 0.5), (double)a];
}

#if CR_GTK == 3
/* The widget's rule: `font` for the widget (inherited by the text), `text` for its text node (colours) */
static void _cr_text_apply_rule(GtkWidget *w, const char *font, const char *text) {
    GtkStyleContext *sc = gtk_widget_get_style_context(w);
    GtkCssProvider *old = (GtkCssProvider *)g_object_get_data(G_OBJECT(w), "cr-text-provider");
    if (old) {
        gtk_style_context_remove_provider(sc, GTK_STYLE_PROVIDER(old));
        g_object_set_data(G_OBJECT(w), "cr-text-provider", NULL);
    }
    if (!font[0] && !text[0]) return;
    char *css = g_strdup_printf("* { %s } text { %s }", font, text);
    GtkCssProvider *provider = gtk_css_provider_new();
    _cr_gtk_css_load(provider, css);
    g_free(css);
    gtk_style_context_add_provider(sc, GTK_STYLE_PROVIDER(provider), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    g_object_set_data_full(G_OBJECT(w), "cr-text-provider", provider, g_object_unref);
}
#else
/* Each distinct rule is a rule of the application's style sheet, chosen by a style class of the widget (GTK 4
   deprecates the style providers of a single widget) */
static void _cr_text_apply_rule(GtkWidget *w, const char *font, const char *text) {
    static GHashTable *classes;
    const char *old = g_object_get_data(G_OBJECT(w), "cr-text-class");
    if (old) {
        gtk_widget_remove_css_class(w, old);
        g_object_set_data(G_OBJECT(w), "cr-text-class", NULL);
    }
    if (!font[0] && !text[0]) return;
    if (!classes) classes = g_hash_table_new(g_str_hash, g_str_equal);
    char *key = g_strdup_printf("%s|%s", font, text);
    char *name = g_hash_table_lookup(classes, key);
    if (name) {
        g_free(key);
    } else {
        name = g_strdup_printf("cr-text-%u", g_hash_table_size(classes));
        char *css = g_strdup_printf(".%s { %s } .%s text { %s }", name, font, name, text);
        GtkCssProvider *provider = gtk_css_provider_new();
        _cr_gtk_css_load(provider, css);
        g_free(css);
        _cr_gtk_css_install_screen(provider, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
        g_object_unref(provider); /* the display holds it */
        g_hash_table_insert(classes, key, name);
    }
    gtk_widget_add_css_class(w, name);
    g_object_set_data(G_OBJECT(w), "cr-text-class", name);
}
#endif

static void _cr_text_style_changed(GtkWidget *w) {
    const char *font = g_object_get_data(G_OBJECT(w), CR_TEXT_KEY_FONT);
    const char *color = g_object_get_data(G_OBJECT(w), CR_TEXT_KEY_COLOR);
    const char *background = g_object_get_data(G_OBJECT(w), CR_TEXT_KEY_BACKGROUND);
    GString *text = g_string_new("");
    if (color) g_string_append_printf(text, "color: %s; ", color);
    if (background) g_string_append_printf(text, "background-color: %s; ", background);
    _cr_text_apply_rule(w, font ?: "", text->str);
    g_string_free(text, TRUE);
    gtk_widget_queue_resize(w);
}

static void _cr_text_set_rule_color(GtkWidget *w, const char *key, NSColor *color) {
    _cr_text_set_rule_part(w, key, color ? _cr_text_css_color(color) : nil);
}

/* --- A change of the theme --- */

#define CR_TEXT_KEPT_COLOR "cr-kept-color"
#define CR_TEXT_KEPT_BACKGROUND "cr-kept-background"

static GList *g_textViews; /* all there are, not retained */

static void _cr_text_view_gone(gpointer data, GObject *view) {
    (void)data;
    g_textViews = g_list_remove(g_textViews, view);
}

static void _cr_text_tag_theme_changed(GtkTextTag *tag, gpointer data) {
    (void)data;
    NSColor *color = _cr_text_kept_color(tag, CR_TEXT_KEPT_TAG_COLOR);
    if (color) _cr_text_tag_set_color(tag, color);
}

/* The semantic colours have other values now: what was made of them is made again */
void _cr_text_views_theme_changed(void) {
    for (GList *l = g_textViews; l; l = l->next) {
        GtkWidget *w = GTK_WIDGET(l->data);
        NSColor *color = _cr_text_kept_color(w, CR_TEXT_KEPT_COLOR);
        NSColor *background = _cr_text_kept_color(w, CR_TEXT_KEPT_BACKGROUND);
        if (color) _cr_text_set_rule_color(w, CR_TEXT_KEY_COLOR, color);
        if (background) _cr_text_set_rule_color(w, CR_TEXT_KEY_BACKGROUND, background);
        if (color || background) _cr_text_style_changed(w);
        gtk_text_tag_table_foreach(gtk_text_buffer_get_tag_table(gtk_text_view_get_buffer(GTK_TEXT_VIEW(w))),
                                   _cr_text_tag_theme_changed, NULL);
    }
}

/* --- The peer --- */

/* --- Undo ---
 * The history is the user's: what the program puts in ends it. GTK 4's text buffer keeps one. GTK 3's does not, and the
 * changes the user makes (typing, deleting, pasting) are kept here: each one is the text and where it was put in or
 * taken out; the ones of one user action, and the characters typed one after the other, are undone together. */

#if CR_GTK == 4

static void _cr_text_program_begin(GtkTextBuffer *buf) { gtk_text_buffer_begin_irreversible_action(buf); }
static void _cr_text_program_end(GtkTextBuffer *buf) { gtk_text_buffer_end_irreversible_action(buf); }
static void _cr_text_history_setup(GtkTextBuffer *buf) { gtk_text_buffer_set_enable_undo(buf, FALSE); }
static void _cr_text_history_enable(GtkTextBuffer *buf, gboolean enabled) { gtk_text_buffer_set_enable_undo(buf, enabled); }

gboolean _cr_text_view_can_undo(GtkWidget *view, gboolean redo) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(view));
    return gtk_text_buffer_get_enable_undo(buf) &&
           (redo ? gtk_text_buffer_get_can_redo(buf) : gtk_text_buffer_get_can_undo(buf));
}

void _cr_text_view_undo(GtkWidget *view, gboolean redo) {
    gtk_widget_activate_action(view, redo ? "text.redo" : "text.undo", NULL);
}

#else

typedef struct {
    gboolean insert;
    int offset, chars, group;
    char *text;
} CRTextEdit;

typedef struct {
    GArray *undo, *redo; /* of CRTextEdit */
    gboolean enabled, applying, quiet;
    int depth, current, counter;
} CRTextHistory;

static void _cr_text_edits_clear(GArray *edits) {
    for (guint i = 0; i < edits->len; i++) g_free(g_array_index(edits, CRTextEdit, i).text);
    g_array_set_size(edits, 0);
}

static void _cr_text_history_free(gpointer data) {
    CRTextHistory *h = data;
    _cr_text_edits_clear(h->undo);
    _cr_text_edits_clear(h->redo);
    g_array_free(h->undo, TRUE);
    g_array_free(h->redo, TRUE);
    g_free(h);
}

static CRTextHistory *_cr_text_history(GtkTextBuffer *buf) {
    return g_object_get_data(G_OBJECT(buf), "cr-text-history");
}

static void _cr_text_record(CRTextHistory *h, gboolean insert, int offset, const char *text, int length) {
    if (!h->enabled || h->applying || h->quiet) return;
    CRTextEdit edit = { insert, offset, (int)g_utf8_strlen(text, length), 0, g_strndup(text, (gsize)length) };
    edit.group = h->depth > 0 ? h->current : ++h->counter;
    /* typing: the character after the one before, in a group of its own, goes with it */
    if (insert && edit.chars == 1 && text[0] != '\n' && h->undo->len > 0) {
        CRTextEdit *last = &g_array_index(h->undo, CRTextEdit, h->undo->len - 1);
        if (last->insert && last->group != edit.group && last->offset + last->chars == offset && !strchr(last->text, '\n') &&
            last->chars < 40) {
            edit.group = last->group;
        }
    }
    g_array_append_val(h->undo, edit);
    _cr_text_edits_clear(h->redo);
}

static void _cr_text_after_insert(GtkTextBuffer *buf, GtkTextIter *location, gchar *text, gint length, gpointer data) {
    (void)data;
    CRTextHistory *h = _cr_text_history(buf);
    if (!h) return;
    _cr_text_record(h, TRUE, gtk_text_iter_get_offset(location) - (int)g_utf8_strlen(text, length), text, length);
}

static void _cr_text_before_delete(GtkTextBuffer *buf, GtkTextIter *start, GtkTextIter *end, gpointer data) {
    (void)data;
    CRTextHistory *h = _cr_text_history(buf);
    if (!h || !h->enabled || h->applying || h->quiet) return;
    gchar *text = gtk_text_buffer_get_text(buf, start, end, FALSE);
    _cr_text_record(h, FALSE, gtk_text_iter_get_offset(start), text, (int)strlen(text));
    g_free(text);
}

static void _cr_text_begin_action(GtkTextBuffer *buf, gpointer data) {
    (void)data;
    CRTextHistory *h = _cr_text_history(buf);
    if (h && h->depth++ == 0) h->current = ++h->counter;
}

static void _cr_text_end_action(GtkTextBuffer *buf, gpointer data) {
    (void)data;
    CRTextHistory *h = _cr_text_history(buf);
    if (h && h->depth > 0) h->depth--;
}

static void _cr_text_history_setup(GtkTextBuffer *buf) {
    CRTextHistory *h = g_new0(CRTextHistory, 1);
    h->undo = g_array_new(FALSE, TRUE, sizeof(CRTextEdit));
    h->redo = g_array_new(FALSE, TRUE, sizeof(CRTextEdit));
    g_object_set_data_full(G_OBJECT(buf), "cr-text-history", h, _cr_text_history_free);
    g_signal_connect_after(buf, "insert-text", G_CALLBACK(_cr_text_after_insert), NULL);
    g_signal_connect(buf, "delete-range", G_CALLBACK(_cr_text_before_delete), NULL);
    g_signal_connect(buf, "begin-user-action", G_CALLBACK(_cr_text_begin_action), NULL);
    g_signal_connect(buf, "end-user-action", G_CALLBACK(_cr_text_end_action), NULL);
}

static void _cr_text_history_enable(GtkTextBuffer *buf, gboolean enabled) {
    CRTextHistory *h = _cr_text_history(buf);
    if (!h) return;
    h->enabled = enabled;
    if (!enabled) {
        _cr_text_edits_clear(h->undo);
        _cr_text_edits_clear(h->redo);
    }
}

static void _cr_text_program_begin(GtkTextBuffer *buf) {
    CRTextHistory *h = _cr_text_history(buf);
    if (h) h->quiet = TRUE;
}

static void _cr_text_program_end(GtkTextBuffer *buf) {
    CRTextHistory *h = _cr_text_history(buf);
    if (!h) return;
    h->quiet = FALSE;
    _cr_text_edits_clear(h->undo);
    _cr_text_edits_clear(h->redo);
}

gboolean _cr_text_view_can_undo(GtkWidget *view, gboolean redo) {
    CRTextHistory *h = _cr_text_history(gtk_text_view_get_buffer(GTK_TEXT_VIEW(view)));
    return h && h->enabled && (redo ? h->redo : h->undo)->len > 0;
}

/* The edits of the last group of the stack are made the other way round, and go to the other stack */
void _cr_text_view_undo(GtkWidget *view, gboolean redo) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(view));
    CRTextHistory *h = _cr_text_history(buf);
    if (!h || !_cr_text_view_can_undo(view, redo)) return;
    GArray *from = redo ? h->redo : h->undo, *to = redo ? h->undo : h->redo;
    int group = g_array_index(from, CRTextEdit, from->len - 1).group;
    h->applying = TRUE;
    gtk_text_buffer_begin_user_action(buf);
    while (from->len > 0 && g_array_index(from, CRTextEdit, from->len - 1).group == group) {
        CRTextEdit edit = g_array_index(from, CRTextEdit, from->len - 1);
        g_array_set_size(from, from->len - 1);
        GtkTextIter a, b;
        /* undo takes an insertion out and puts a deletion back; redo does what was done */
        if (edit.insert != redo) {
            gtk_text_buffer_get_iter_at_offset(buf, &a, edit.offset);
            gtk_text_buffer_get_iter_at_offset(buf, &b, edit.offset + edit.chars);
            gtk_text_buffer_delete(buf, &a, &b);
            gtk_text_buffer_place_cursor(buf, &a);
        } else {
            gtk_text_buffer_get_iter_at_offset(buf, &a, edit.offset);
            gtk_text_buffer_insert(buf, &a, edit.text, -1);
            gtk_text_buffer_place_cursor(buf, &a);
        }
        g_array_append_val(to, edit);
    }
    gtk_text_buffer_end_user_action(buf);
    h->applying = FALSE;
}

#endif

static void _cr_text_changed(GtkTextBuffer *buf, gpointer widget);

CRViewPeer _crb_text_view_create(void) {
    GtkWidget *tv = gtk_text_view_new();
    gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(tv), GTK_WRAP_WORD_CHAR);
    gtk_text_view_set_left_margin(GTK_TEXT_VIEW(tv), 6);
    gtk_text_view_set_right_margin(GTK_TEXT_VIEW(tv), 6);
    gtk_text_view_set_top_margin(GTK_TEXT_VIEW(tv), 4);
    gtk_text_view_set_bottom_margin(GTK_TEXT_VIEW(tv), 4);
    g_signal_connect(gtk_text_view_get_buffer(GTK_TEXT_VIEW(tv)), "changed", G_CALLBACK(_cr_text_changed), tv);
    _cr_text_history_setup(gtk_text_view_get_buffer(GTK_TEXT_VIEW(tv))); /* allowsUndo turns it on */
    g_textViews = g_list_prepend(g_textViews, tv);
    g_object_weak_ref(G_OBJECT(tv), _cr_text_view_gone, NULL);
#if CR_GTK == 3
    _cr_text_connect_menu_keys(tv);
#endif
    return tv;
}

NSString *_crb_text_view_string(CRViewPeer peer) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(peer));
    GtkTextIter start, end;
    gtk_text_buffer_get_bounds(buf, &start, &end);
    gchar *text = gtk_text_buffer_get_text(buf, &start, &end, FALSE);
    NSString *res = text ? [NSString stringWithUTF8String:text] : @"";
    g_free(text);
    return res;
}

void _crb_text_view_set_string(CRViewPeer peer, NSString *string) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(peer));
    _cr_text_program_begin(buf);
    gtk_text_buffer_set_text(buf, string ? [string UTF8String] : "", -1);
    _cr_text_program_end(buf);
    GtkTextIter end;
    gtk_text_buffer_get_end_iter(buf, &end);
    gtk_text_buffer_place_cursor(buf, &end);
}

void _crb_text_view_append(CRViewPeer peer, NSString *string, NSDictionary *attributes) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(peer));
    GtkTextIter end;
    gtk_text_buffer_get_end_iter(buf, &end);
    GtkTextTag *tag = _cr_text_tag_for(buf, attributes);
    const char *s = [string UTF8String];
    /* a selection stays what it is, an insertion point at the end moves along (the marks at the end would take the
       text into a selection which reaches it) */
    GtkTextIter a, b;
    BOOL selected = gtk_text_buffer_get_selection_bounds(buf, &a, &b);
    int from = gtk_text_iter_get_offset(&a), to = gtk_text_iter_get_offset(&b);
    _cr_text_program_begin(buf);
    if (tag) gtk_text_buffer_insert_with_tags(buf, &end, s, -1, tag, NULL);
    else gtk_text_buffer_insert(buf, &end, s, -1);
    _cr_text_program_end(buf);
    if (selected) {
        gtk_text_buffer_get_iter_at_offset(buf, &a, from);
        gtk_text_buffer_get_iter_at_offset(buf, &b, to);
        gtk_text_buffer_select_range(buf, &a, &b);
    }
}

void _crb_text_view_set_font(CRViewPeer peer, NSFont *font) {
    GtkWidget *w = peer;
    if (font) {
        char *declarations = _cr_font_declarations(font);
        g_object_set_data_full(G_OBJECT(w), CR_TEXT_KEY_FONT, declarations, g_free);
    } else {
        g_object_set_data(G_OBJECT(w), CR_TEXT_KEY_FONT, NULL);
    }
    _cr_text_style_changed(w);
    _cr_text_override(gtk_text_view_get_buffer(GTK_TEXT_VIEW(peer)), CR_TEXT_OVERRIDE_FONT, font, nil);
}

void _crb_text_view_set_text_color(CRViewPeer peer, NSColor *color) {
    _cr_text_set_rule_color(peer, CR_TEXT_KEY_COLOR, color);
    _cr_text_keep_color(peer, CR_TEXT_KEPT_COLOR, color);
    _cr_text_style_changed(peer);
    _cr_text_override(gtk_text_view_get_buffer(GTK_TEXT_VIEW(peer)), CR_TEXT_OVERRIDE_COLOR, nil, color);
}

void _crb_text_view_set_background(CRViewPeer peer, NSColor *color) {
    _cr_text_set_rule_color(peer, CR_TEXT_KEY_BACKGROUND, color);
    _cr_text_keep_color(peer, CR_TEXT_KEPT_BACKGROUND, color);
    _cr_text_style_changed(peer);
}

/* The margins are the defaults and the inset */
void _crb_text_view_set_inset(CRViewPeer peer, CGFloat width, CGFloat height) {
    GtkTextView *tv = GTK_TEXT_VIEW(peer);
    gtk_text_view_set_left_margin(tv, 6 + (int)width);
    gtk_text_view_set_right_margin(tv, 6 + (int)width);
    gtk_text_view_set_top_margin(tv, 4 + (int)height);
    gtk_text_view_set_bottom_margin(tv, 4 + (int)height);
}

void _crb_text_view_set_options(CRViewPeer peer, BOOL selectable, BOOL allowsUndo, BOOL findable) {
    GtkTextView *tv = GTK_TEXT_VIEW(peer);
    /* text which cannot be selected shows no insertion point, and is not in the way of the keys */
    gtk_text_view_set_cursor_visible(tv, selectable && gtk_text_view_get_editable(tv));
    _cr_text_history_enable(gtk_text_view_get_buffer(tv), allowsUndo ? TRUE : FALSE);
    g_object_set_data(G_OBJECT(peer), "cr-text-findable", findable ? GINT_TO_POINTER(1) : NULL);
}

BOOL _crb_text_view_selection(CRViewPeer peer, NSRange *range) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(peer));
    GtkTextIter a, b;
    gtk_text_buffer_get_selection_bounds(buf, &a, &b); /* equal: the insertion point */
    NSUInteger from = _cr_text_index_of(buf, gtk_text_iter_get_offset(&a));
    NSUInteger to = _cr_text_index_of(buf, gtk_text_iter_get_offset(&b));
    *range = NSMakeRange(from, to - from);
    return YES;
}

void _crb_text_view_set_selection(CRViewPeer peer, NSRange range) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(peer));
    NSUInteger end = range.location + range.length;
    if (end < range.location) end = NSUIntegerMax; /* overflow: to the end */
    int from = _cr_text_offset_of(buf, range.location), to = _cr_text_offset_of(buf, end);
    GtkTextIter a, b;
    gtk_text_buffer_get_iter_at_offset(buf, &a, from);
    gtk_text_buffer_get_iter_at_offset(buf, &b, to);
    gtk_text_buffer_select_range(buf, &a, &b);
}

void _crb_text_view_set_editable(CRViewPeer peer, BOOL editable) {
    GtkTextView *tv = GTK_TEXT_VIEW(peer);
    gtk_text_view_set_editable(tv, editable ? TRUE : FALSE);
    gtk_text_view_set_cursor_visible(tv, editable ? TRUE : FALSE);
}

/* The end of a text which is not all laid out yet: GTK lays lines out in idle time and the height of the text grows
   while it does, so a scroll to the end which was right a moment ago falls short. The end is followed on every frame
   until the height has not changed for a few of them (or the user took the view somewhere else: not followed then). */
typedef struct {
    double upper, value;
    int stable, frames;
} CRTextTail;

static gboolean _cr_text_tail_tick(GtkWidget *w, GdkFrameClock *clock, gpointer data) {
    (void)clock;
    CRTextTail *tail = data;
    GtkAdjustment *adj = gtk_scrollable_get_vadjustment(GTK_SCROLLABLE(w));
    gboolean done = !adj || tail->frames >= 300;
    if (!done) {
        double upper = gtk_adjustment_get_upper(adj), page = gtk_adjustment_get_page_size(adj);
        if (page <= 1) { /* no size yet */
            tail->frames++;
            return G_SOURCE_CONTINUE;
        }
        if (tail->value >= 0 && gtk_adjustment_get_value(adj) != tail->value) {
            done = TRUE; /* the user scrolled */
        } else {
            tail->stable = upper == tail->upper ? tail->stable + 1 : 0;
            tail->upper = upper;
            gtk_adjustment_set_value(adj, upper - page);
            tail->value = gtk_adjustment_get_value(adj);
            tail->frames++;
            done = tail->stable >= 4;
        }
    }
    if (!done) return G_SOURCE_CONTINUE;
    g_object_set_data(G_OBJECT(w), "cr-text-tail", NULL); /* frees the data */
    return G_SOURCE_REMOVE;
}

/* Text which came after the request is not what was asked to be shown (the program asks again for the end) */
static void _cr_text_changed(GtkTextBuffer *buf, gpointer widget) {
    (void)buf;
    CRTextTail *tail = g_object_get_data(G_OBJECT(widget), "cr-text-tail");
    if (tail) tail->frames = 300;
}

static void _cr_text_follow_end(GtkWidget *w) {
    CRTextTail *tail = g_object_get_data(G_OBJECT(w), "cr-text-tail");
    if (tail) { /* running: starts over */
        tail->stable = tail->frames = 0;
        tail->value = -1;
        return;
    }
    tail = g_new0(CRTextTail, 1);
    tail->value = -1;
    g_object_set_data_full(G_OBJECT(w), "cr-text-tail", tail, g_free);
    gtk_widget_add_tick_callback(w, _cr_text_tail_tick, tail, NULL);
}

/* Is the view on its way to the end, and did nobody take it somewhere else? */
static BOOL _cr_text_goes_to_end(GtkWidget *w, GtkAdjustment *adj) {
    CRTextTail *tail = g_object_get_data(G_OBJECT(w), "cr-text-tail");
    return tail && tail->frames < 300 && (tail->value < 0 || gtk_adjustment_get_value(adj) == tail->value);
}

/* The view is what a scroll view scrolls: its part which shows, and the height of all the text. As in AppKit, where a
   scroll is made at once, a view which was told to show the end is there, also while GTK still lays out the last lines:
   a program which follows the end asks for it before it adds the next text. */
BOOL _crb_text_view_visible_rect(CRViewPeer peer, NSRect *visible, CGFloat *contentHeight) {
    GtkWidget *w = peer;
    GtkWidget *parent = gtk_widget_get_parent(w);
    /* a text view is scrollable: the scrolled window takes it as it is, without a viewport */
    if (!parent || !GTK_IS_SCROLLED_WINDOW(parent)) return NO;
    GtkAdjustment *vertical = gtk_scrollable_get_vadjustment(GTK_SCROLLABLE(w));
    if (!vertical || !gtk_widget_get_mapped(w)) return NO;
    double page = gtk_adjustment_get_page_size(vertical), upper = gtk_adjustment_get_upper(vertical);
    if (page <= 1) return NO;
    int width = _cr_gtk_width(w);
    double height = upper > page ? upper : page;
    double y = _cr_text_goes_to_end(w, vertical) ? height - page : gtk_adjustment_get_value(vertical);
    *visible = NSMakeRect(0, y, width, page);
    *contentHeight = height;
    return YES;
}

void _crb_text_view_scroll_to(CRViewPeer peer, NSInteger offset) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(peer));
    GtkTextIter it;
    if (offset < 0) {
        _cr_text_follow_end(peer);
        return;
    }
    CRTextTail *tail = g_object_get_data(G_OBJECT(peer), "cr-text-tail");
    if (tail) tail->frames = 300; /* the end is not wanted any more */
    gtk_text_buffer_get_iter_at_offset(buf, &it, _cr_text_offset_of(buf, (NSUInteger)offset));
    /* Right away the view may not have a size yet: the mark is scrolled to once it has */
    /* (the mark stays: the scroll is made when the lines are laid out, and needs it until then) */
    GtkTextMark *mark = gtk_text_buffer_get_mark(buf, "cr-scroll");
    if (mark) gtk_text_buffer_move_mark(buf, mark, &it);
    else mark = gtk_text_buffer_create_mark(buf, "cr-scroll", &it, FALSE);
    gtk_text_view_scroll_to_mark(GTK_TEXT_VIEW(peer), mark, 0.0, FALSE, 0.0, 0.0);
    if (offset == 0) {
        /* the first line is at the top margin: the top of the text is wanted, margin and all */
        GtkAdjustment *adj = gtk_scrollable_get_vadjustment(GTK_SCROLLABLE(peer));
        if (adj) gtk_adjustment_set_value(adj, gtk_adjustment_get_lower(adj));
    }
}

/* --- Find --- */

static NSString *g_findString; /* what the Find menu searches, for all the text views */

@implementation NSTextView (CRFind)

/* The sender's tag says which of NSFindPanelAction's: 7 use the selection for find, 2 next, 3 previous */
- (void)performFindPanelAction:(id)sender {
    if (!g_object_get_data(G_OBJECT(_peer), "cr-text-findable")) return;
    NSInteger tag = [sender respondsToSelector:@selector(tag)] ? [(NSMenuItem *)sender tag] : 1;
    NSRange selection = self.selectedRange;
    if (tag == 7 || (tag == 1 && selection.length)) {
        if (selection.length) g_findString = [self.string substringWithRange:selection];
        return;
    }
    if ((tag != 2 && tag != 3) || !g_findString.length) return;
    /* case does not matter; the search wraps around the end (or the start) of the text */
    NSString *haystack = self.string.lowercaseString, *needle = g_findString.lowercaseString;
    NSUInteger length = haystack.length, size = needle.length;
    if (!size || size > length) return;
    NSUInteger last = length - size, start = tag == 2 ? selection.location + selection.length : selection.location;
    NSInteger places = (NSInteger)last + 1;
    for (NSInteger step = 0; step < places; step++) {
        /* forward: from the end of the selection on; backward: from the place before its start */
        NSInteger at = tag == 2 ? ((NSInteger)start + step) % places : ((NSInteger)start - 1 - step) % places;
        if (at < 0) at += places;
        /* a match does not begin on the low half of an emoji (a selection may have begun there) */
        if (at > 0 && ([haystack characterAtIndex:(NSUInteger)at] & 0xFC00) == 0xDC00 &&
            ([haystack characterAtIndex:(NSUInteger)at - 1] & 0xFC00) == 0xD800) {
            continue;
        }
        NSUInteger i = 0;
        while (i < size && [haystack characterAtIndex:(NSUInteger)at + i] == [needle characterAtIndex:i]) i++;
        if (i < size) continue;
        NSRange found = NSMakeRange((NSUInteger)at, size);
        self.selectedRange = found;
        [self scrollRangeToVisible:found];
        return;
    }
}

@end

@implementation NSTextView (CRUndo)
- (void)undo:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(undo:)); }
- (void)redo:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(redo:)); }
@end
