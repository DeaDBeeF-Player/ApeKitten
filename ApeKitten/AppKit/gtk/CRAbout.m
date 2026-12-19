/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The About panel on GTK (backend/_crb_app.h), the same for both versions, and the reader of its RTF credits */

#import "../_CRAppKitInternal.h"
#import <stdlib.h>
#import <string.h>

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

static void _cr_buf_insert(GtkTextBuffer *buf, GtkTextTag *boldTag, BOOL bold, const char *s, gssize len) {
    if (len == 0) return;
    GtkTextIter end;
    gtk_text_buffer_get_end_iter(buf, &end);
    if (bold && boldTag) {
        gtk_text_buffer_insert_with_tags(buf, &end, s, len, boldTag, NULL);
    } else {
        gtk_text_buffer_insert(buf, &end, s, len);
    }
}

/* A minimal RTF reader for Credits.rtf. It gives the plain text and the bold and italic runs (both scoped to their
   group, \b0 \i0 \plain end them); it understands \uN with its fallback characters (\ucN, default 1, \uc0 none; a
   fallback is plain text or one \'hh), UTF-16 surrogate pairs in two \u escapes, \'hh (Windows 1252), the special
   characters (\~ \- \_ \emdash \endash \bullet \lquote \rquote \ldblquote \rdblquote \tab \par \line ...), and skips the
   groups \*, \fonttbl, \colortbl, \stylesheet, \info and \pict. Fonts, colours, sizes and alignment are ignored. */
typedef struct {
    BOOL bold, italic;
    int uc; /* the number of fallback characters after \uN */
} _CRRTFState;

typedef struct {
    GString *text;
    NSUInteger count; /* characters in `text` */
    NSMutableArray<NSValue *> *bold, *italic;
    uint32_t high; /* a high surrogate which waits for its low one */
} _CRRTFOut;

static void _cr_rtf_add_run(NSMutableArray<NSValue *> *runs, NSUInteger pos, NSUInteger n) {
    NSValue *last = runs.lastObject;
    if (last && last.rangeValue.location + last.rangeValue.length == pos) {
        runs[runs.count - 1] = [NSValue valueWithRange:NSMakeRange(last.rangeValue.location, last.rangeValue.length + n)];
    } else {
        [runs addObject:[NSValue valueWithRange:NSMakeRange(pos, n)]];
    }
}

static void _cr_rtf_emit_char(_CRRTFOut *o, const _CRRTFState *st, gunichar c);

/* Appends valid UTF-8 */
static void _cr_rtf_emit(_CRRTFOut *o, const _CRRTFState *st, const char *s, gssize len) {
    if (len < 0) len = (gssize)strlen(s);
    if (len == 0) return;
    if (o->high) { /* a high surrogate without its low one */
        o->high = 0;
        _cr_rtf_emit_char(o, st, 0xFFFD);
    }
    NSUInteger n = (NSUInteger)g_utf8_strlen(s, len);
    if (st->bold) _cr_rtf_add_run(o->bold, o->count, n);
    if (st->italic) _cr_rtf_add_run(o->italic, o->count, n);
    g_string_append_len(o->text, s, len);
    o->count += n;
}

static void _cr_rtf_emit_char(_CRRTFOut *o, const _CRRTFState *st, gunichar c) {
    if (!g_unichar_validate(c) || c == 0) c = 0xFFFD;
    char u8[8];
    gint n = g_unichar_to_utf8(c, u8);
    _cr_rtf_emit(o, st, u8, n);
}

/* \'hh: Windows 1252 (what the RTF files of macOS declare with \ansicpg1252); 0x80..0x9f differ from Latin 1 */
static gunichar _cr_rtf_cp1252(uint8_t b) {
    static const gunichar high[32] = {
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
    };
    return (b >= 0x80 && b < 0xA0) ? high[b - 0x80] : b;
}

static BOOL _cr_rtf_is_alpha(uint8_t c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }

/* The first index after `count` fallback characters of a \uN, from `i`: a fallback is one byte of text or one \'hh;
   line ends are not text; a group edge or any other control word ends the fallback, nothing more is skipped */
static NSUInteger _cr_rtf_skip_fallback(const uint8_t *b, NSUInteger i, NSUInteger len, int count) {
    while (count > 0 && i < len) {
        uint8_t c = b[i];
        if (c == '\r' || c == '\n') { i++; continue; }
        if (c == '{' || c == '}') break;
        if (c == '\\') {
            if (i + 1 < len && b[i + 1] == '\'') {
                i = MIN(i + 4, len);
            } else {
                break;
            }
        } else {
            i++;
        }
        count--;
    }
    return i;
}

NSString *_CRRTFParse(const uint8_t *bytes, NSUInteger len, NSArray<NSValue *> **boldRanges, NSArray<NSValue *> **italicRanges) {
    static const struct { const char *word; gunichar c; } specials[] = {
        { "emdash", 0x2014 }, { "endash", 0x2013 }, { "emspace", 0x2003 }, { "enspace", 0x2002 }, { "bullet", 0x2022 },
        { "lquote", 0x2018 }, { "rquote", 0x2019 }, { "ldblquote", 0x201C }, { "rdblquote", 0x201D }, { "tab", '\t' },
        { "par", '\n' }, { "line", '\n' },
    };
    _CRRTFOut o = { g_string_new(NULL), 0, [NSMutableArray array], [NSMutableArray array], 0 };
    _CRRTFState cur = { NO, NO, 1 }, stack[64];
    int depth = 0, skipDepth = 0;
    NSUInteger i = 0;
    while (i < len) {
        uint8_t c = bytes[i];
        if (c == '{') {
            if (depth < 64) stack[depth] = cur;
            depth++;
            i++;
            if (skipDepth == 0 && i < len && bytes[i] == '\\') {
                if ((i + 1 < len && bytes[i + 1] == '*') ||
                    (i + 8 <= len && memcmp(bytes + i, "\\fonttbl", 8) == 0) ||
                    (i + 9 <= len && memcmp(bytes + i, "\\colortbl", 9) == 0) ||
                    (i + 11 <= len && memcmp(bytes + i, "\\stylesheet", 11) == 0) ||
                    (i + 5 <= len && memcmp(bytes + i, "\\info", 5) == 0) ||
                    (i + 5 <= len && memcmp(bytes + i, "\\pict", 5) == 0)) {
                    skipDepth = depth;
                }
            }
            continue;
        }
        if (c == '}') {
            if (skipDepth == depth) skipDepth = 0;
            if (depth > 0) {
                depth--;
                if (depth < 64) cur = stack[depth];
            }
            i++;
            continue;
        }
        if (skipDepth > 0) {
            /* an escaped brace does not end the skipped group */
            i += (c == '\\' && i + 1 < len && (bytes[i + 1] == '{' || bytes[i + 1] == '}' || bytes[i + 1] == '\\')) ? 2 : 1;
            continue;
        }
        if (c == '\r' || c == '\n') { i++; continue; }
        if (c != '\\') {
            NSUInteger start = i;
            while (i < len && bytes[i] != '\\' && bytes[i] != '{' && bytes[i] != '}' && bytes[i] != '\r' && bytes[i] != '\n') i++;
            if (g_utf8_validate((const char *)(bytes + start), (gssize)(i - start), NULL)) {
                _cr_rtf_emit(&o, &cur, (const char *)(bytes + start), (gssize)(i - start));
            } else {
                for (NSUInteger k = start; k < i; k++) _cr_rtf_emit_char(&o, &cur, _cr_rtf_cp1252(bytes[k]));
            }
            continue;
        }
        i++; /* the backslash */
        if (i >= len) break;
        uint8_t next = bytes[i];
        if (!_cr_rtf_is_alpha(next)) {
            i++;
            switch (next) {
            case '\n': case '\r':
                if (next == '\r' && i < len && bytes[i] == '\n') i++;
                _cr_rtf_emit(&o, &cur, "\n", 1);
                break;
            case '\\': case '{': case '}': {
                char lit = (char)next;
                _cr_rtf_emit(&o, &cur, &lit, 1);
                break;
            }
            case '\'':
                if (i + 1 < len && g_ascii_isxdigit(bytes[i]) && g_ascii_isxdigit(bytes[i + 1])) {
                    char hex[3] = { (char)bytes[i], (char)bytes[i + 1], 0 };
                    _cr_rtf_emit_char(&o, &cur, _cr_rtf_cp1252((uint8_t)strtoul(hex, NULL, 16)));
                    i += 2;
                }
                break;
            case '~': _cr_rtf_emit_char(&o, &cur, 0x00A0); break; /* no-break space */
            case '-': _cr_rtf_emit_char(&o, &cur, 0x00AD); break; /* optional hyphen */
            case '_': _cr_rtf_emit_char(&o, &cur, 0x2011); break; /* no-break hyphen */
            default: break; /* \* outside a group start, \| \: ...: nothing */
            }
            continue;
        }
        char word[32];
        NSUInteger wlen = 0;
        while (i < len && _cr_rtf_is_alpha(bytes[i])) {
            if (wlen < sizeof(word) - 1) word[wlen++] = (char)bytes[i];
            i++;
        }
        word[wlen] = 0;
        BOOL hasParam = NO;
        long param = 0;
        if (i < len && (bytes[i] == '-' || (bytes[i] >= '0' && bytes[i] <= '9'))) {
            hasParam = YES;
            BOOL neg = (bytes[i] == '-');
            if (neg) i++;
            while (i < len && bytes[i] >= '0' && bytes[i] <= '9') {
                if (param < 100000000) param = param * 10 + (bytes[i] - '0');
                i++;
            }
            if (neg) param = -param;
        }
        if (i < len && bytes[i] == ' ') i++; /* the delimiter */
        if (strcmp(word, "b") == 0) {
            cur.bold = (!hasParam || param != 0);
        } else if (strcmp(word, "i") == 0) {
            cur.italic = (!hasParam || param != 0);
        } else if (strcmp(word, "plain") == 0) {
            cur.bold = cur.italic = NO;
        } else if (strcmp(word, "uc") == 0 && hasParam) {
            cur.uc = param < 0 ? 0 : (int)MIN(param, 16L);
        } else if (strcmp(word, "u") == 0 && hasParam) {
            uint32_t code = (uint32_t)(param < 0 ? param + 65536 : param);
            if (code >= 0xD800 && code <= 0xDBFF) {
                if (o.high) { /* two high surrogates in a row */
                    o.high = 0;
                    _cr_rtf_emit_char(&o, &cur, 0xFFFD);
                }
                o.high = code;
            } else if (code >= 0xDC00 && code <= 0xDFFF) {
                gunichar uc = 0xFFFD;
                if (o.high) uc = 0x10000 + (((o.high - 0xD800) << 10) | (code - 0xDC00));
                o.high = 0;
                _cr_rtf_emit_char(&o, &cur, uc);
            } else {
                _cr_rtf_emit_char(&o, &cur, code);
            }
            i = _cr_rtf_skip_fallback(bytes, i, len, cur.uc);
        } else {
            for (NSUInteger k = 0; k < sizeof(specials) / sizeof(specials[0]); k++) {
                if (strcmp(word, specials[k].word) == 0) {
                    _cr_rtf_emit_char(&o, &cur, specials[k].c);
                    break;
                }
            }
        }
    }
    if (o.high) {
        o.high = 0;
        _cr_rtf_emit_char(&o, &cur, 0xFFFD);
    }
    if (boldRanges) *boldRanges = o.bold;
    if (italicRanges) *italicRanges = o.italic;
    NSString *result = @(o.text->str);
    g_string_free(o.text, TRUE);
    return result;
}

/* Puts the credits of an RTF document into the text buffer, the bold and italic runs with their tags */
static void _cr_about_load_rtf(GtkTextBuffer *buf, GtkTextTag *boldTag, GtkTextTag *italicTag, const uint8_t *bytes,
                               NSUInteger len) {
    NSArray<NSValue *> *bold = nil, *italic = nil;
    NSString *text = _CRRTFParse(bytes, len, &bold, &italic);
    gtk_text_buffer_set_text(buf, [text UTF8String], -1);
    NSArray<NSValue *> *runs[2] = { bold, italic };
    GtkTextTag *tags[2] = { boldTag, italicTag };
    for (int k = 0; k < 2; k++) {
        if (!tags[k]) continue;
        for (NSValue *v in runs[k]) {
            GtkTextIter from, to;
            gtk_text_buffer_get_iter_at_offset(buf, &from, (gint)v.rangeValue.location);
            gtk_text_buffer_get_iter_at_offset(buf, &to, (gint)(v.rangeValue.location + v.rangeValue.length));
            gtk_text_buffer_apply_tag(buf, tags[k], &from, &to);
        }
    }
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
    if (g_get_prgname()) {
        GtkWidget *icon = _cr_gtk_image_new_icon(g_get_prgname(), 64);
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
        NSString *verText = [NSString stringWithFormat:@"Version %@", version];
        GtkWidget *verLbl = gtk_label_new([verText UTF8String]);
        _cr_gtk_add_class(verLbl, "cr-about-version");
        _cr_gtk_box_append(header, verLbl);
    }
    _cr_gtk_box_append(vbox, header);

    /* Middle scrollable credits view (single view, no tabs) */
    GtkTextBuffer *buf = gtk_text_buffer_new(NULL);
    GtkTextTag *boldTag = gtk_text_buffer_create_tag(buf, "bold", "weight", PANGO_WEIGHT_BOLD, NULL);
    GtkTextTag *italicTag = gtk_text_buffer_create_tag(buf, "italic", "style", PANGO_STYLE_ITALIC, NULL);
    id credits = options[@"Credits"];
    NSString *creditsStr = [credits isKindOfClass:[NSString class]] ? credits : ([credits respondsToSelector:@selector(string)] ? [credits string] : nil);
    NSString *rtfPath = (!creditsStr.length) ? [[NSBundle mainBundle] pathForResource:@"Credits" ofType:@"rtf"] : nil;
    NSData *rtfData = rtfPath ? [NSData dataWithContentsOfFile:rtfPath] : nil;
    if (rtfData.length > 0) {
        _cr_about_load_rtf(buf, boldTag, italicTag, (const uint8_t *)rtfData.bytes, rtfData.length);
    } else if (creditsStr.length > 0) {
        _cr_buf_insert(buf, boldTag, NO, [creditsStr UTF8String], -1);
    } else {
        NSArray *sections = options[@"CreditSections"];
        if ([sections isKindOfClass:[NSArray class]]) {
            for (NSDictionary *section in sections) {
                NSString *title = section[@"title"];
                NSArray *names = section[@"names"];
                if (!title || ![names isKindOfClass:[NSArray class]]) continue;
                _cr_buf_insert(buf, boldTag, YES, [title UTF8String], -1);
                _cr_buf_insert(buf, boldTag, NO, "\n\n", 2);
                for (NSString *n in names) {
                    _cr_buf_insert(buf, boldTag, NO, "    ", 4);
                    _cr_buf_insert(buf, boldTag, NO, [n UTF8String], -1);
                    _cr_buf_insert(buf, boldTag, NO, "\n", 1);
                }
                _cr_buf_insert(buf, boldTag, NO, "\n", 1);
            }
        }
        NSString *license = options[@"License"];
        if (license.length > 0) {
            _cr_buf_insert(buf, boldTag, NO, [license UTF8String], -1);
        }
    }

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
