/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The text view on GTK (GtkTextView, backend/_crb_textview.h) */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_textview.h"

/* The tag for a set of text attributes (font, colour), made once; NULL for none */
static GtkTextTag *_cr_text_tag_for(GtkTextBuffer *buf, NSDictionary *attrs) {
    NSFont *font = attrs[NSFontAttributeName];
    NSColor *color = attrs[NSForegroundColorAttributeName];
    if (!font && !color) return NULL;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (color) [color getRed:&r green:&g blue:&b alpha:&a];
    char name[256];
    snprintf(name, sizeof(name), "cr-%s-%g-%d-%.3f-%.3f-%.3f-%.3f", font ? [font.fontName UTF8String] : "",
             font ? (double)font.pointSize : 0.0, font && font.isBold ? 1 : 0, (double)r, (double)g, (double)b, (double)a);
    GtkTextTagTable *table = gtk_text_buffer_get_tag_table(buf);
    GtkTextTag *tag = gtk_text_tag_table_lookup(table, name);
    if (tag) return tag;
    tag = gtk_text_buffer_create_tag(buf, name, NULL);
    if (font) {
        PangoFontDescription *desc = pango_font_description_new();
        NSString *fam = font.fontName ?: _CRSystemFontFamily();
        pango_font_description_set_family(desc, [fam UTF8String]);
        pango_font_description_set_absolute_size(desc, font.pointSize * PANGO_SCALE);
        if (font.isBold) pango_font_description_set_weight(desc, PANGO_WEIGHT_BOLD);
        g_object_set(tag, "font-desc", desc, NULL);
        pango_font_description_free(desc);
    }
    if (color) {
        GdkRGBA rgba = { (float)r, (float)g, (float)b, (float)a };
        g_object_set(tag, "foreground-rgba", &rgba, NULL);
    }
    return tag;
}

CRViewPeer _crb_text_view_create(void) {
    GtkWidget *tv = gtk_text_view_new();
    gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(tv), GTK_WRAP_WORD_CHAR);
    gtk_text_view_set_left_margin(GTK_TEXT_VIEW(tv), 6);
    gtk_text_view_set_right_margin(GTK_TEXT_VIEW(tv), 6);
    gtk_text_view_set_top_margin(GTK_TEXT_VIEW(tv), 4);
    gtk_text_view_set_bottom_margin(GTK_TEXT_VIEW(tv), 4);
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
    gtk_text_buffer_set_text(buf, string ? [string UTF8String] : "", -1);
}

void _crb_text_view_append(CRViewPeer peer, NSString *string, NSDictionary *attributes) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(peer));
    GtkTextIter end;
    gtk_text_buffer_get_end_iter(buf, &end);
    GtkTextTag *tag = _cr_text_tag_for(buf, attributes);
    const char *s = [string UTF8String];
    if (tag) gtk_text_buffer_insert_with_tags(buf, &end, s, -1, tag, NULL);
    else gtk_text_buffer_insert(buf, &end, s, -1);
}

/* GtkTextView keeps the theme's font and colours, its own margins and selection, and is scrolled by the scroll view as
   a whole */
void _crb_text_view_set_font(CRViewPeer peer, NSFont *font) { (void)peer; (void)font; }
void _crb_text_view_set_text_color(CRViewPeer peer, NSColor *color) { (void)peer; (void)color; }
void _crb_text_view_set_background(CRViewPeer peer, NSColor *color) { (void)peer; (void)color; }
void _crb_text_view_set_inset(CRViewPeer peer, CGFloat width, CGFloat height) { (void)peer; (void)width; (void)height; }
void _crb_text_view_set_options(CRViewPeer peer, BOOL selectable, BOOL allowsUndo, BOOL findable) {
    (void)peer; (void)selectable; (void)allowsUndo; (void)findable;
}
BOOL _crb_text_view_selection(CRViewPeer peer, NSRange *range) { (void)peer; (void)range; return NO; }
void _crb_text_view_set_selection(CRViewPeer peer, NSRange range) { (void)peer; (void)range; }
BOOL _crb_text_view_visible_rect(CRViewPeer peer, NSRect *visible, CGFloat *contentHeight) {
    (void)peer; (void)visible; (void)contentHeight;
    return NO;
}

void _crb_text_view_set_editable(CRViewPeer peer, BOOL editable) {
    gtk_text_view_set_editable(GTK_TEXT_VIEW(peer), editable ? TRUE : FALSE);
}

void _crb_text_view_scroll_to(CRViewPeer peer, NSInteger offset) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(peer));
    GtkTextIter it;
    if (offset < 0) gtk_text_buffer_get_end_iter(buf, &it);
    else gtk_text_buffer_get_iter_at_offset(buf, &it, (int)offset);
    /* Right away the view may not have a size yet: the mark is scrolled to once it has */
    GtkTextMark *mark = gtk_text_buffer_create_mark(buf, NULL, &it, FALSE);
    gtk_text_view_scroll_to_mark(GTK_TEXT_VIEW(peer), mark, 0.0, FALSE, 0.0, 0.0);
    gtk_text_buffer_delete_mark(buf, mark);
}

#if CR_GTK == 4
/* The text view of GTK 4 can undo; that of GTK 3 cannot, and NSTextView does not take the actions there */
@implementation NSTextView (CRUndo)
- (void)undo:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(undo:)); }
- (void)redo:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(redo:)); }
@end
#endif
