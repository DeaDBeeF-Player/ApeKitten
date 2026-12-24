/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The About panel on GTK (backend/_crb_app.h), the same for both versions; its credits are in _CRAboutCredits.m */

#import "_cr_internal_gtk.h"
#import "../_CRAboutCredits.h"
#import "../../Foundation/_CRLocalization.h"
#import <AppKit/NSFont.h>

static void _cr_about_destroyed_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    *(GtkWidget **)user_data = NULL;
}

static gboolean _cr_about_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer ud) {
    (void)c; (void)keycode; (void)state;
    if (keyval == GDK_KEY_Escape) {
        gtk_window_close(GTK_WINDOW(ud));
        return TRUE;
    }
    return FALSE;
}

/* Puts the credits into the text buffer, the runs whose font is bold or italic with their tags. The ranges of the
   string are UTF-16, the buffer counts characters (code points). */
static void _cr_about_load_credits(GtkTextBuffer *buf, GtkTextTag *boldTag, GtkTextTag *italicTag,
                                   NSAttributedString *credits) {
    NSString *text = credits.string;
    gtk_text_buffer_set_text(buf, [text UTF8String], -1);
    NSUInteger length = text.length, characters = 0;
    gint *at = calloc(length + 1, sizeof(*at)); /* the character where each UTF-16 unit is */
    for (NSUInteger i = 0; i < length; i++) {
        at[i] = (gint)characters;
        if (i + 1 < length && ([text characterAtIndex:i] & 0xFC00) == 0xD800 &&
            ([text characterAtIndex:i + 1] & 0xFC00) == 0xDC00) {
            at[++i] = (gint)characters;
        }
        characters++;
    }
    at[length] = (gint)characters;
    [credits enumerateAttribute:NSFontAttributeName
                        inRange:NSMakeRange(0, length)
                        options:0
                     usingBlock:^(id font, NSRange range, BOOL *stop) {
                         (void)stop;
                         if (![font isKindOfClass:[NSFont class]]) return;
                         GtkTextTag *tags[2] = { [font isBold] ? boldTag : NULL, [font isItalic] ? italicTag : NULL };
                         for (int k = 0; k < 2; k++) {
                             if (!tags[k]) continue;
                             GtkTextIter from, to;
                             gtk_text_buffer_get_iter_at_offset(buf, &from, at[range.location]);
                             gtk_text_buffer_get_iter_at_offset(buf, &to, at[range.location + range.length]);
                             gtk_text_buffer_apply_tag(buf, tags[k], &from, &to);
                         }
                     }];
    free(at);
}

/* Custom About panel matching macOS: app icon, bold name, version, single scrollable credits view (no tabs), copyright */
void _crb_app_show_about_panel(NSDictionary *options) {
    static GtkWidget *dialog;
    if (dialog) {
        gtk_window_present(GTK_WINDOW(dialog));
        return;
    }
    dialog = _cr_gtk_window_new();
    gtk_window_set_title(GTK_WINDOW(dialog), "");
    gtk_window_set_resizable(GTK_WINDOW(dialog), FALSE);
    gtk_window_set_default_size(GTK_WINDOW(dialog), 320, 380);
    g_signal_connect(dialog, "destroy", G_CALLBACK(_cr_about_destroyed_cb), &dialog);
    GtkEventController *keys = _cr_gtk_add_key(dialog, GTK_PHASE_BUBBLE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_about_key_cb), dialog);

    GtkWidget *vbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    _cr_gtk_set_child(dialog, vbox);

    /* Top header: icon, app name, version */
    GtkWidget *header = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
    gtk_widget_set_margin_top(header, 16);
    gtk_widget_set_margin_bottom(header, 12);
    gtk_widget_set_margin_start(header, 16);
    gtk_widget_set_margin_end(header, 16);
    gtk_widget_set_halign(header, GTK_ALIGN_CENTER);
    id iconImage = options[@"ApplicationIcon"];
    GtkWidget *icon = [iconImage isKindOfClass:[NSImage class]] ? _cr_image_widget_for_nsimage(iconImage, 64) : NULL;
    if (!icon && g_get_prgname()) icon = _cr_gtk_image_new_icon(g_get_prgname(), 64);
    if (icon) {
        gtk_widget_set_name(icon, "cr-about-icon");
        gtk_widget_set_margin_bottom(icon, 6);
        _cr_gtk_box_append(header, icon);
    }
    NSString *name = options[@"ApplicationName"];
    if (!name && g_get_prgname()) name = @(g_get_prgname());
    if (name.length > 0) {
        GtkWidget *nameLbl = gtk_label_new([name UTF8String]);
        _cr_gtk_add_class(nameLbl, "cr-about-title");
        _cr_gtk_box_append(header, nameLbl);
    }
    NSString *version = options[@"ApplicationVersion"] ?: options[@"Version"];
    if (version.length > 0) {
        NSString *verText = [NSString stringWithFormat:_CRLocalized(@"Version %@"), version];
        GtkWidget *verLbl = gtk_label_new([verText UTF8String]);
        _cr_gtk_add_class(verLbl, "cr-about-version");
        _cr_gtk_box_append(header, verLbl);
    }
    _cr_gtk_box_append(vbox, header);

    /* Middle scrollable credits view (single view, no tabs) */
    GtkTextBuffer *buf = gtk_text_buffer_new(NULL);
    GtkTextTag *boldTag = gtk_text_buffer_create_tag(buf, "bold", "weight", PANGO_WEIGHT_BOLD, NULL);
    GtkTextTag *italicTag = gtk_text_buffer_create_tag(buf, "italic", "style", PANGO_STYLE_ITALIC, NULL);
    _cr_about_load_credits(buf, boldTag, italicTag, _CRAboutCredits(options));

    if (gtk_text_buffer_get_char_count(buf) > 0) {
        _cr_gtk_box_append(vbox, gtk_separator_new(GTK_ORIENTATION_HORIZONTAL));
        GtkWidget *tv =gtk_text_view_new_with_buffer(buf);
        gtk_text_view_set_editable(GTK_TEXT_VIEW(tv), FALSE);
        gtk_text_view_set_cursor_visible(GTK_TEXT_VIEW(tv), FALSE);
        gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(tv), GTK_WRAP_WORD_CHAR);
        gtk_text_view_set_left_margin(GTK_TEXT_VIEW(tv), 14);
        gtk_text_view_set_right_margin(GTK_TEXT_VIEW(tv), 14);
        gtk_text_view_set_top_margin(GTK_TEXT_VIEW(tv), 10);
        gtk_text_view_set_bottom_margin(GTK_TEXT_VIEW(tv), 10);
        _cr_gtk_add_class(tv, "cr-about-credits");

        GtkWidget *sw = _cr_gtk_scrolled_new();
        gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(sw), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
        gtk_scrolled_window_set_min_content_height(GTK_SCROLLED_WINDOW(sw), 170);
        gtk_widget_set_vexpand(sw, TRUE);
        gtk_widget_set_hexpand(sw, TRUE);
        _cr_gtk_set_child(sw, tv);
        _cr_gtk_box_append(vbox, sw);
    }
    g_object_unref(buf);

    /* Bottom copyright */
    NSString *copyright = options[@"Copyright"];
    if (copyright.length > 0) {
        _cr_gtk_box_append(vbox, gtk_separator_new(GTK_ORIENTATION_HORIZONTAL));
        GtkWidget *cpLbl = gtk_label_new([copyright UTF8String]);
        _cr_gtk_add_class(cpLbl, "cr-about-copyright");
        _cr_gtk_label_set_wrap(cpLbl, TRUE, PANGO_WRAP_WORD); /* the default mode */
        gtk_label_set_justify(GTK_LABEL(cpLbl), GTK_JUSTIFY_CENTER);
        gtk_label_set_max_width_chars(GTK_LABEL(cpLbl), 44);
        gtk_widget_set_margin_top(cpLbl, 10);
        gtk_widget_set_margin_bottom(cpLbl, 12);
        gtk_widget_set_margin_start(cpLbl, 16);
        gtk_widget_set_margin_end(cpLbl, 16);
        _cr_gtk_box_append(vbox, cpLbl);
    }

    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l; l = l->next) {
        GtkWindow *w = GTK_WINDOW(l->data);
        BOOL active = gtk_window_is_active(w) && w != GTK_WINDOW(dialog);
        if (active) gtk_window_set_transient_for(GTK_WINDOW(dialog), w);
        if (active) break;
    }
    _cr_gtk_toplevels_free(tops);
    gtk_window_set_focus(GTK_WINDOW(dialog), NULL);
    gtk_window_present(GTK_WINDOW(dialog));
}
