/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Text with GDI+ (_cr_win32.h): DrawString and MeasureString with the typographic string format, its alignment and its
 * trimming. A layout is one line per paragraph, none of them wrapped; one which is wider than the maximum is trimmed
 * with an ellipsis by GDI+.
 */
#ifdef _WIN32

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <objidl.h>
#include <gdiplus.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#include "_cr_win32.h"

namespace {

struct Line {
    int start, length; /* in the text */
    float width;       /* points */
    float room;        /* the width it is given: what it may take before it is trimmed */
    wchar_t *shown;    /* the line cut to its room with an ellipsis, when it is too long (NULL: the text is shown) */
    int shown_length;
};

} // namespace

struct _CRTextLayout {
    Gdiplus::Font *font;
    wchar_t *text;
    Line *lines;
    int nlines;
    int alignment;
    float line_height, widest;
    double max_width; /* points, 0: none */
    bool slant;       /* italic was asked for and the face has none: the lines are sheared */
};

namespace {

BOOL CALLBACK start_gdiplus(PINIT_ONCE once, PVOID param, PVOID *context) {
    (void)once;
    (void)param;
    (void)context;
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR token = 0;
    return Gdiplus::GdiplusStartup(&token, &input, NULL) == Gdiplus::Ok;
}

/* Text may be measured before anything was drawn; starting GDI+ again is counted by it and harmless */
int ensure_gdiplus(void) {
    static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
    return InitOnceExecuteOnce(&once, start_gdiplus, NULL, NULL) != 0;
}

int available(const wchar_t *face) {
    Gdiplus::FontFamily family(face);
    return family.IsAvailable();
}

/* The generic family and format of GDI+ are single objects (made on first use, without a lock of their own): threads
   which draw text take turns to make their fonts and formats from them */
SRWLOCK g_shared_lock = SRWLOCK_INIT;

Gdiplus::StringFormat *typographic_format(void) {
    AcquireSRWLockExclusive(&g_shared_lock);
    Gdiplus::StringFormat *format = Gdiplus::StringFormat::GenericTypographic()->Clone();
    ReleaseSRWLockExclusive(&g_shared_lock);
    return format;
}

/* The traits of CRFontTraits (backend/_crb_text.h). GDI+ has regular and bold only: Semibold is bold, Medium regular. */
enum { TRAIT_BOLD = 1, TRAIT_ITALIC = 2 };

double run_ascent(const Gdiplus::Font *font);

/* Whether italic was asked for and the font, which has no italic face, is the upright one: drawn sheared (the way
   Pango's fontconfig does for a family without an italic) */
bool needs_slant(const Gdiplus::Font *font, int traits) {
    return font && (traits & TRAIT_ITALIC) && !(font->GetStyle() & Gdiplus::FontStyleItalic);
}

/* Whether the transform of the context skews, rotates or mirrors: DrawString of Wine's GDI+ draws the text upright under
   that */
bool skewed(struct CGContext *c) {
    double m[6];
    _cr_gfx_get_ctm(c, m);
    return fabs(m[1]) > 1e-9 || fabs(m[2]) > 1e-9 || m[0] < 0.0 || m[3] < 0.0;
}

/* Draws the text as outlines filled under the transform of the graphics, and sheared by `k` about the baseline at y
   first (0.2 is the usual slant of an italic, NSObliquenessAttributeName's too; 0: not sheared, for a context whose
   transform skews the text itself). `at` is the top left of the text (the rectangle of its alignment for a layout);
   `format` as for DrawString. */
void fill_sheared_text(Gdiplus::Graphics *g, const wchar_t *text, int count, const Gdiplus::Font *font,
                       const Gdiplus::RectF &at, const Gdiplus::StringFormat *format, const Gdiplus::Brush *brush,
                       double y, float k) {
    Gdiplus::FontFamily face;
    if (count <= 0 || font->GetFamily(&face) != Gdiplus::Ok) return;
    Gdiplus::GraphicsPath path;
    if (path.AddString(text, count, &face, font->GetStyle(), font->GetSize(), at, format) != Gdiplus::Ok) return;
    Gdiplus::Matrix saved;
    g->GetTransform(&saved);
    Gdiplus::Matrix shear(1.0f, 0.0f, -k, 1.0f, (Gdiplus::REAL)(k * y), 0.0f);
    g->MultiplyTransform(&shear, Gdiplus::MatrixOrderPrepend);
    Gdiplus::SmoothingMode smoothing = g->GetSmoothingMode();
    g->SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g->FillPath(brush, &path);
    g->SetSmoothingMode(smoothing);
    g->SetTransform(&saved);
}

/* Whether the family has an italic (or oblique) face of its own, as GDI lists the faces. Italic is asked of GDI+ only
   for such a family; for another one this code draws the upright face sheared (fill_sheared_text), the same on every
   system (what GDI+ does for a style the face lacks is not the same on all of them).
   The answers are kept (the last few families); called with g_shared_lock held. */
struct ItalicAnswer {
    wchar_t face[LF_FACESIZE];
    bool has;
};
ItalicAnswer g_italic_answers[8];
int g_italic_next = 0;

int CALLBACK italic_face_found(const LOGFONTW *lf, const TEXTMETRICW *tm, DWORD type, LPARAM param) {
    (void)tm;
    (void)type;
    if (lf->lfItalic) *(bool *)param = true;
    return 1;
}

bool has_italic_face(const wchar_t *face) {
    for (const ItalicAnswer &a : g_italic_answers) {
        if (a.face[0] && !_wcsicmp(a.face, face)) return a.has;
    }
    bool has = false;
    HDC dc = GetDC(NULL);
    if (dc) {
        LOGFONTW wanted;
        memset(&wanted, 0, sizeof(wanted));
        wanted.lfCharSet = DEFAULT_CHARSET;
        wcsncpy(wanted.lfFaceName, face, LF_FACESIZE - 1);
        EnumFontFamiliesExW(dc, &wanted, italic_face_found, (LPARAM)&has, 0);
        ReleaseDC(NULL, dc);
    }
    ItalicAnswer &slot = g_italic_answers[g_italic_next++ % 8];
    wcsncpy(slot.face, face, LF_FACESIZE - 1);
    slot.face[LF_FACESIZE - 1] = 0;
    slot.has = has;
    return has;
}

/* The generic names the shared code uses, and those of macOS, stand for faces of this system: false for another name */
bool generic_face(const char *name, wchar_t face[256]) {
    face[0] = 0;
    if (!name || !*name || !_stricmp(name, "Sans") || !_stricmp(name, "Sans-Serif")) {
        NONCLIENTMETRICSW metrics;
        metrics.cbSize = sizeof(metrics);
        if (SystemParametersInfoW(SPI_GETNONCLIENTMETRICS, sizeof(metrics), &metrics, 0)) {
            wcsncpy(face, metrics.lfMessageFont.lfFaceName, 255);
        }
    } else if (!_stricmp(name, "Monospace") || !_stricmp(name, "Menlo") || !_stricmp(name, "Monaco")
               || !_stricmp(name, "SF Mono")) {
        wcscpy(face, available(L"Consolas") ? L"Consolas" : L"Courier New");
    } else if (!_stricmp(name, "Serif")) {
        wcscpy(face, L"Times New Roman");
    } else {
        return false;
    }
    return true;
}

int CALLBACK any_face_found(const LOGFONTW *lf, const TEXTMETRICW *tm, DWORD type, LPARAM param) {
    (void)lf;
    (void)tm;
    (void)type;
    *(bool *)param = true;
    return 0;
}

/* Whether GDI has the face: also a bitmap font, and a name which the font substitutes of the registry map to another
   face ("MS Shell Dlg", "Helv") */
bool gdi_has_face(const wchar_t *face) {
    if (wcslen(face) >= LF_FACESIZE) return false;
    bool has = false;
    HDC dc = GetDC(NULL);
    if (dc) {
        LOGFONTW wanted;
        memset(&wanted, 0, sizeof(wanted));
        wanted.lfCharSet = DEFAULT_CHARSET;
        wcscpy(wanted.lfFaceName, face);
        EnumFontFamiliesExW(dc, &wanted, any_face_found, (LPARAM)&has, 0);
        ReleaseDC(NULL, dc);
    }
    return has;
}

/* GDI+ takes outline fonts only: a face it has not gives way to the generic sans serif one */
Gdiplus::Font *create_font(const char *name, float size, int traits) {
    wchar_t face[256];
    if (!generic_face(name, face) && !MultiByteToWideChar(CP_UTF8, 0, name, -1, face, 256)) {
        face[0] = 0;
    }
    int style = (traits & TRAIT_BOLD ? Gdiplus::FontStyleBold : 0) | (traits & TRAIT_ITALIC ? Gdiplus::FontStyleItalic : 0);
    Gdiplus::FontFamily family(face);
    AcquireSRWLockExclusive(&g_shared_lock);
    const Gdiplus::FontFamily *chosen = family.IsAvailable() ? &family : Gdiplus::FontFamily::GenericSansSerif();
    if (style & Gdiplus::FontStyleItalic) {
        wchar_t chosen_face[LF_FACESIZE] = L"";
        if (chosen->GetFamilyName(chosen_face) != Gdiplus::Ok || !has_italic_face(chosen_face)) {
            style &= ~Gdiplus::FontStyleItalic; /* the upright face, drawn sheared (needs_slant) */
        }
    }
    /* a style the family lacks makes the font fail: give up the italic first (then drawn sheared), then the bold */
    if (!chosen->IsStyleAvailable(style)) style &= ~Gdiplus::FontStyleItalic;
    if (!chosen->IsStyleAvailable(style)) style = Gdiplus::FontStyleRegular;
    Gdiplus::Font *font = new Gdiplus::Font(chosen, size, style, Gdiplus::UnitPixel); /* one point per unit */
    ReleaseSRWLockExclusive(&g_shared_lock);
    if (font && font->GetLastStatus() != Gdiplus::Ok) {
        delete font;
        font = NULL;
    }
    return font;
}

/* How the system smooths text; -1: not read yet. The override is for tests. */
volatile LONG g_system_mode = -1;
volatile LONG g_system_contrast = 4;
volatile LONG g_override_mode = -1;

void read_system_smoothing(void) {
    BOOL on = FALSE;
    LONG mode = CR_TEXT_SMOOTH_OFF;
    if (SystemParametersInfoW(SPI_GETFONTSMOOTHING, 0, &on, 0) && on) {
        UINT type = 0;
        mode = CR_TEXT_SMOOTH_GRAY;
        if (SystemParametersInfoW(SPI_GETFONTSMOOTHINGTYPE, 0, &type, 0) && type == FE_FONTSMOOTHINGCLEARTYPE) {
            mode = CR_TEXT_SMOOTH_LCD;
        }
    }
    /* 1000 to 2200 (1400 by default) is 0 to 12 (4) of GDI+ */
    UINT contrast = 1400;
    LONG level = 4;
    if (SystemParametersInfoW(SPI_GETFONTSMOOTHINGCONTRAST, 0, &contrast, 0) && contrast >= 1000 && contrast <= 2200) {
        level = (LONG)((contrast - 1000 + 50) / 100);
    }
    InterlockedExchange(&g_system_contrast, level);
    InterlockedExchange(&g_system_mode, mode);
}

/* `opaque`: the target has no alpha, so ClearType has what to blend with */
volatile LONG g_last_drawn = -1; /* what the last drawing of text used (for tests: GDI+ of Wine ignores the hint) */

/* Returns the CR_TEXT_SMOOTH_ mode it asked GDI+ for */
int setup_text(Gdiplus::Graphics *g, bool opaque = false, int flags = 0) {
    int mode = _cr_win32_text_smoothing();
    if (flags & (CRContextTextNoAntialias | CRContextTextAntialiasDisallowed)) {
        mode = CR_TEXT_SMOOTH_OFF;
    } else if ((flags & (CRContextTextNoSmoothing | CRContextTextSmoothingDisallowed)) && mode == CR_TEXT_SMOOTH_LCD) {
        mode = CR_TEXT_SMOOTH_GRAY; /* what macOS calls smoothing is the heavier, fringed kind */
    }
    if (mode == CR_TEXT_SMOOTH_OFF) {
        g->SetTextRenderingHint(Gdiplus::TextRenderingHintSingleBitPerPixelGridFit);
        return CR_TEXT_SMOOTH_OFF;
    }
    g->SetTextContrast((UINT)g_system_contrast);
    if (mode == CR_TEXT_SMOOTH_LCD && opaque) {
        g->SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);
        return CR_TEXT_SMOOTH_LCD;
    }
    g->SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    return CR_TEXT_SMOOTH_GRAY;
}

void setup_format(Gdiplus::StringFormat *format, const Gdiplus::Font *font, int alignment) {
    format->SetFormatFlags(format->GetFormatFlags() | Gdiplus::StringFormatFlagsNoWrap
                           | Gdiplus::StringFormatFlagsMeasureTrailingSpaces);
    format->SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    format->SetAlignment(alignment == 1 ? Gdiplus::StringAlignmentCenter
                         : alignment == 2 ? Gdiplus::StringAlignmentFar : Gdiplus::StringAlignmentNear);
    Gdiplus::REAL tab = font->GetSize() * 2.2f; /* about eight spaces */
    format->SetTabStops(0.0f, 1, &tab);
}

/* The width of the line on its own, measured at `scale` device pixels per point (hinted glyphs differ with it) */
float natural_width(const wchar_t *text, int length, const Gdiplus::Font *font, const Gdiplus::StringFormat *format,
                    double scale) {
    if (!length) return 0;
    Gdiplus::Bitmap bitmap(1, 1, PixelFormat32bppPARGB);
    Gdiplus::Graphics g(&bitmap);
    setup_text(&g);
    g.ScaleTransform((Gdiplus::REAL)scale, (Gdiplus::REAL)scale);
    Gdiplus::RectF box;
    if (g.MeasureString(text, length, font, Gdiplus::PointF(0, 0), format, &box) != Gdiplus::Ok) return 0;
    return box.Width;
}

/* The width of the line as it is trimmed into `room` */
float trimmed_width(const wchar_t *text, int length, const Gdiplus::Font *font, const Gdiplus::StringFormat *format,
                    double scale, float room, float height) {
    Gdiplus::Bitmap bitmap(1, 1, PixelFormat32bppPARGB);
    Gdiplus::Graphics g(&bitmap);
    setup_text(&g);
    g.ScaleTransform((Gdiplus::REAL)scale, (Gdiplus::REAL)scale);
    Gdiplus::RectF box;
    Gdiplus::RectF limit(0, 0, room, height * 1.5f);
    if (g.MeasureString(text, length, font, limit, format, &box) != Gdiplus::Ok || box.Width > room) return room;
    return box.Width;
}

/* The longest beginning of the line which fits `limit` with an ellipsis after it. GDI+ trims by itself (the format says
   so), but Wine's GDI+ does not: it lets the text run on to the edge of the box. Returns NULL when nothing can be cut. */
wchar_t *ellipsized(const wchar_t *text, int length, const Gdiplus::Font *font, const Gdiplus::StringFormat *format,
                    double scale, float limit, int *shown_length) {
    wchar_t *buffer = (wchar_t *)calloc((size_t)length + 2, sizeof(wchar_t));
    if (!buffer) return NULL;
    int low = 0, high = length; /* characters kept: `low` fits, the answer is the largest which does */
    while (low < high) {
        int middle = (low + high + 1) / 2;
        memcpy(buffer, text, (size_t)middle * sizeof(wchar_t));
        buffer[middle] = 0x2026;
        if (natural_width(buffer, middle + 1, font, format, scale) <= limit) low = middle;
        else high = middle - 1;
    }
    /* (a pair of surrogates is not cut in the middle) */
    if (low > 0 && low < length && (text[low - 1] & 0xFC00) == 0xD800) low--;
    memcpy(buffer, text, (size_t)low * sizeof(wchar_t));
    buffer[low] = 0x2026;
    *shown_length = low + 1;
    return buffer;
}

} // namespace

extern "C" {

int _cr_win32_text_smoothing(void) {
    LONG mode = g_override_mode;
    if (mode >= 0) return (int)mode;
    if (g_system_mode < 0) read_system_smoothing();
    return (int)g_system_mode;
}

int _cr_win32_text_last_drawn(void) {
    return (int)g_last_drawn;
}

void _cr_win32_text_smoothing_changed(void) {
    read_system_smoothing();
}

void _cr_win32_text_smoothing_override(int mode) {
    InterlockedExchange(&g_override_mode, mode >= 0 && mode <= CR_TEXT_SMOOTH_LCD ? mode : -1);
}

struct _CRTextLayout *_cr_gp_text_create(struct CGContext *context, const char *text, const char *family, double size,
                                         int traits, int alignment, double max_width) {
    if (!ensure_gdiplus()) return NULL;
    _CRTextLayout *layout = (_CRTextLayout *)calloc(1, sizeof(*layout));
    if (!layout) return NULL;
    layout->alignment = alignment;
    layout->max_width = max_width > 0.0 ? max_width : 0.0;
    double scale = context ? _cr_gfx_pixel_scale(context) : 1.0;
    if (!(scale > 0.0)) scale = 1.0;

    if (!text) text = "";
    int length = MultiByteToWideChar(CP_UTF8, 0, text, -1, NULL, 0);
    layout->text = (wchar_t *)calloc((size_t)(length > 0 ? length : 1), sizeof(wchar_t));
    if (layout->text && length > 0) MultiByteToWideChar(CP_UTF8, 0, text, -1, layout->text, length);
    int count = 1;
    for (const wchar_t *p = layout->text; p && *p; p++) count += *p == L'\n';
    layout->lines = (Line *)calloc((size_t)count, sizeof(Line));
    layout->font = create_font(family, (float)(size > 0.0 ? size : 13.0), traits);
    layout->slant = needs_slant(layout->font, traits);
    if (!layout->text || !layout->lines || !layout->font) {
        _cr_gp_text_release(layout);
        return NULL;
    }

    Gdiplus::StringFormat *format = typographic_format();
    if (!format) {
        _cr_gp_text_release(layout);
        return NULL;
    }
    setup_format(format, layout->font, alignment);
    {
        Gdiplus::Bitmap bitmap(1, 1, PixelFormat32bppPARGB);
        Gdiplus::Graphics g(&bitmap);
        setup_text(&g);
        layout->line_height = layout->font->GetHeight(&g);
    }

    const wchar_t *start = layout->text;
    for (int i = 0; i < count; i++) {
        const wchar_t *end = start;
        while (*end && *end != L'\n') end++;
        Line *line = &layout->lines[layout->nlines++];
        line->start = (int)(start - layout->text);
        line->length = (int)(end - start);
        if (line->length > 0 && start[line->length - 1] == L'\r') line->length--;
        line->width = natural_width(start, line->length, layout->font, format, scale);
        line->room = line->width;
        float limit = (float)layout->max_width;
        if (limit > 0 && line->width > limit) {
            /* a text which fits at scale 1 is not trimmed because it is a little wider at another scale */
            if (scale == 1.0 || natural_width(start, line->length, layout->font, format, 1.0) > limit) {
                line->room = limit;
                line->shown = ellipsized(start, line->length, layout->font, format, scale, limit, &line->shown_length);
                line->width = line->shown ? natural_width(line->shown, line->shown_length, layout->font, format, scale)
                                          : trimmed_width(start, line->length, layout->font, format, scale, limit,
                                                          layout->line_height);
                if (line->width > limit) line->width = limit;
            }
        }
        if (line->width > layout->widest) layout->widest = line->width;
        start = *end ? end + 1 : end;
    }
    delete format;
    return layout;
}

void _cr_gp_text_size(struct _CRTextLayout *layout, double *width, double *height) {
    *width = layout ? ceil(layout->widest - 1e-3) : 0;
    *height = layout ? ceil((double)layout->line_height * layout->nlines - 1e-3) : 0;
}

long _cr_gp_text_line_count(struct _CRTextLayout *layout) {
    return layout ? layout->nlines : 0;
}

void _cr_gp_text_draw(struct _CRTextLayout *layout, struct CGContext *c, const double rgba[4]) {
    if (!layout) return;
    Gdiplus::Graphics *g = (Gdiplus::Graphics *)_cr_gfx_begin_text(c);
    if (!g) return;
    InterlockedExchange(&g_last_drawn, setup_text(g, _cr_gfx_target_opaque(c) != 0, _cr_gfx_text_flags(c)));
    BYTE k[4];
    for (int i = 0; i < 4; i++) k[i] = (BYTE)(rgba[i] > 0 ? (rgba[i] < 1 ? rgba[i] * 255.0 + 0.5 : 255) : 0);
    Gdiplus::SolidBrush brush(Gdiplus::Color(k[3], k[0], k[1], k[2]));
    Gdiplus::StringFormat *format = typographic_format();
    if (!format) {
        _cr_gfx_end_text(c);
        return;
    }
    setup_format(format, layout->font, layout->alignment);
    float box = layout->max_width > 0 ? (float)layout->max_width : layout->widest;
    bool skew = skewed(c);
    for (int i = 0; i < layout->nlines; i++) {
        const Line &line = layout->lines[i];
        if (!line.length) continue;
        /* the rectangle of the alignment; wider than the box for a line which is let through at this scale */
        float room = line.room > box ? line.room : box;
        Gdiplus::RectF rect(0, (float)i * layout->line_height, room, layout->line_height * 1.5f);
        const wchar_t *shown = line.shown ? line.shown : layout->text + line.start;
        int shown_length = line.shown ? line.shown_length : line.length;
        if (layout->slant || skew) {
            fill_sheared_text(g, shown, shown_length, layout->font, rect, format, &brush,
                              rect.Y + run_ascent(layout->font), layout->slant ? 0.2f : 0.0f);
        } else {
            g->DrawString(shown, shown_length, layout->font, rect, format, &brush);
        }
    }
    delete format;
    _cr_gfx_end_text(c);
}

void _cr_gp_text_release(struct _CRTextLayout *layout) {
    if (!layout) return;
    delete layout->font;
    if (layout->lines) {
        for (int i = 0; i < layout->nlines; i++) free(layout->lines[i].shown);
    }
    free(layout->lines);
    free(layout->text);
    free(layout);
}

void _cr_gp_font_metrics(const char *family, double size, int traits, double *line_height, double *ascent) {
    *line_height = size * 1.2;
    *ascent = size;
    if (!ensure_gdiplus()) return;
    Gdiplus::Font *font = create_font(family, (float)(size > 0.0 ? size : 13.0), traits);
    if (!font) return;
    Gdiplus::FontFamily face;
    if (font->GetFamily(&face) == Gdiplus::Ok) {
        int style = font->GetStyle();
        double em = face.GetEmHeight(style);
        if (em > 0) {
            Gdiplus::Bitmap bitmap(1, 1, PixelFormat32bppPARGB);
            Gdiplus::Graphics g(&bitmap);
            setup_text(&g);
            *line_height = font->GetHeight(&g);
            *ascent = font->GetSize() * face.GetCellAscent(style) / em;
        }
    }
    delete font;
}

/* --- Single line runs --- */

namespace {

/* The UTF-16 of the bytes (malloc, NUL-terminated); *count its length, 0 for nothing. *right_to_left: the run was embedded as
   a text from right to left (_crb_text.h); the two characters which say so are left out, as the format says it. */
wchar_t *run_text(const char *utf8, size_t byte_len, int *count, bool *right_to_left) {
    *count = 0;
    *right_to_left = false;
    if (!utf8 || !byte_len || byte_len > 0x7fffffff) return NULL;
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, (int)byte_len, NULL, 0);
    if (n <= 0) return NULL;
    wchar_t *text = (wchar_t *)calloc((size_t)n + 1, sizeof(wchar_t));
    if (!text) return NULL;
    *count = MultiByteToWideChar(CP_UTF8, 0, utf8, (int)byte_len, text, n);
    if (*count > 2 && text[0] == 0x202B && text[*count - 1] == 0x202C) {
        *right_to_left = true;
        *count -= 2;
        memmove(text, text + 1, (size_t)*count * sizeof(wchar_t));
        text[*count] = 0;
    }
    return text;
}

/* The format of a run: no wrapping, no trimming, trailing spaces count, and no tab stops of the layouts (a tab is not
   a thing a run holds) */
Gdiplus::StringFormat *run_format(bool right_to_left) {
    Gdiplus::StringFormat *format = typographic_format();
    if (!format) return NULL;
    format->SetFormatFlags(format->GetFormatFlags() | Gdiplus::StringFormatFlagsNoWrap
                           | Gdiplus::StringFormatFlagsMeasureTrailingSpaces
                           | (right_to_left ? Gdiplus::StringFormatFlagsDirectionRightToLeft : 0));
    format->SetTrimming(Gdiplus::StringTrimmingNone);
    format->SetAlignment(Gdiplus::StringAlignmentNear);
    return format;
}

/* How far below the top of the line box the baseline is (the cell ascent of the face at the size of the font) */
double run_ascent(const Gdiplus::Font *font) {
    Gdiplus::FontFamily face;
    if (font->GetFamily(&face) != Gdiplus::Ok) return font->GetSize();
    int style = font->GetStyle();
    double em = face.GetEmHeight(style);
    return em > 0 ? font->GetSize() * face.GetCellAscent(style) / em : font->GetSize();
}

} // namespace

extern "C" {

void _cr_gp_run_metrics(const char *family, double size, int traits, double *ascent, double *descent, double *leading) {
    *ascent = size;
    *descent = size * 0.2;
    *leading = 0;
    if (!ensure_gdiplus()) return;
    Gdiplus::Font *font = create_font(family, (float)(size > 0.0 ? size : 13.0), traits);
    if (!font) return;
    Gdiplus::FontFamily face;
    if (font->GetFamily(&face) == Gdiplus::Ok) {
        int style = font->GetStyle();
        double em = face.GetEmHeight(style);
        if (em > 0) {
            double scale = font->GetSize() / em;
            *ascent = face.GetCellAscent(style) * scale;
            *descent = face.GetCellDescent(style) * scale;
            double gap = (double)face.GetLineSpacing(style) * scale - *ascent - *descent;
            *leading = gap > 0 ? gap : 0;
        }
    }
    delete font;
}

double _cr_gp_run_measure(const char *family, double size, int traits, const char *utf8, size_t byte_len) {
    int count;
    bool right_to_left;
    wchar_t *text = run_text(utf8, byte_len, &count, &right_to_left);
    if (!text) return 0;
    double width = 0;
    if (ensure_gdiplus()) {
        Gdiplus::Font *font = create_font(family, (float)(size > 0.0 ? size : 13.0), traits);
        Gdiplus::StringFormat *format = run_format(right_to_left);
        if (font && format) width = natural_width(text, count, font, format, 1.0);
        delete format;
        delete font;
    }
    free(text);
    return width;
}

void _cr_gp_run_draw(struct CGContext *c, double x, double baseline_y, const char *family, double size, int traits,
                     const double rgba[4], const char *utf8, size_t byte_len) {
    int count;
    bool right_to_left;
    wchar_t *text = run_text(utf8, byte_len, &count, &right_to_left);
    if (!text) return;
    if (ensure_gdiplus()) {
        Gdiplus::Font *font = create_font(family, (float)(size > 0.0 ? size : 13.0), traits);
        Gdiplus::StringFormat *format = run_format(right_to_left);
        Gdiplus::Graphics *g = font && format ? (Gdiplus::Graphics *)_cr_gfx_begin_text(c) : NULL;
        if (g) {
            InterlockedExchange(&g_last_drawn, setup_text(g, _cr_gfx_target_opaque(c) != 0, _cr_gfx_text_flags(c)));
            BYTE k[4];
            for (int i = 0; i < 4; i++) k[i] = (BYTE)(rgba[i] > 0 ? (rgba[i] < 1 ? rgba[i] * 255.0 + 0.5 : 255) : 0);
            Gdiplus::SolidBrush brush(Gdiplus::Color(k[3], k[0], k[1], k[2]));
            Gdiplus::PointF top((Gdiplus::REAL)x, (Gdiplus::REAL)(baseline_y - run_ascent(font)));
            bool slant = needs_slant(font, traits);
            /* (from right to left the text begins at the right edge of its rectangle, which is as wide as the text) */
            float room = right_to_left ? natural_width(text, count, font, format, 1.0) : 1e5f;
            Gdiplus::RectF place(top.X, top.Y, room, 1e4f);
            if (slant || skewed(c)) {
                fill_sheared_text(g, text, count, font, place, format, &brush, baseline_y, slant ? 0.2f : 0.0f);
            } else if (right_to_left) {
                g->DrawString(text, count, font, place, format, &brush);
            } else {
                g->DrawString(text, count, font, top, format, &brush);
            }
            _cr_gfx_end_text(c);
        }
        delete format;
        delete font;
    }
    free(text);
}

} // extern "C"

namespace {

int compare_faces(const void *a, const void *b) {
    return _wcsicmp((const wchar_t *)a, (const wchar_t *)b);
}

} // namespace

int _cr_gp_font_family_exists(const char *family) {
    wchar_t face[256];
    if (!family || !*family) return 0;
    if (generic_face(family, face)) return 1;
    if (!MultiByteToWideChar(CP_UTF8, 0, family, -1, face, 256)) return 0;
    return (ensure_gdiplus() && available(face)) || gdi_has_face(face);
}

void _cr_gp_font_families(void (*add)(const char *name, void *data), void *data) {
    if (!ensure_gdiplus()) return;
    Gdiplus::InstalledFontCollection collection;
    INT count = collection.GetFamilyCount();
    if (count <= 0) return;
    Gdiplus::FontFamily *families = new Gdiplus::FontFamily[count];
    wchar_t (*names)[LF_FACESIZE] = (wchar_t (*)[LF_FACESIZE])calloc((size_t)count, sizeof(*names));
    INT found = 0;
    int n = 0;
    if (families && names && collection.GetFamilies(count, families, &found) == Gdiplus::Ok) {
        for (int i = 0; i < found; i++) {
            if (families[i].GetFamilyName(names[n]) == Gdiplus::Ok && names[n][0] != L'@') n++;
        }
    }
    if (n) qsort(names, (size_t)n, sizeof(*names), compare_faces);
    for (int i = 0; i < n; i++) {
        if (i && !_wcsicmp(names[i], names[i - 1])) continue;
        char name[LF_FACESIZE * 4];
        if (WideCharToMultiByte(CP_UTF8, 0, names[i], -1, name, sizeof(name), NULL, NULL)) add(name, data);
    }
    free(names);
    delete[] families;
}

} // extern "C"

#endif /* _WIN32 */
