/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Tests of the PDF icon parser (ApeKitten/PDF): 17 icons, hand written PDFs with exact expectations, a
 * golden text dump of three icons, and robustness (truncated, byte flipped and random content, hostile structure).
 * Suite "pdf" (--suite=pdf). Plain C, no GTK: with -DPDFICON_STANDALONE this file has a main() of its own and
 * `make test-pdf-asan` builds it with AddressSanitizer and UBSan.
 *
 * Environment: PDFICON_IMAGES_DIR (the 17 PDFs, default: tests/data/pdficon/icons), PDFICON_DATA_DIR
 * (tests/data/pdficon, the golden files), PDFICON_UPDATE_GOLDEN=1 (rewrite the golden files from the current output).
 */
#include <dirent.h>
#include <math.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../ApeKitten/PDF/pdficon.h"
#include "test_harness.h"
#include "pdficon_test_dir.h"

#ifdef PDFICON_STANDALONE
int g_tests_run, g_tests_failed, g_current_test_failed, g_tests_skipped, g_current_test_skipped;
int g_tests_expected_failed, g_tests_unexpected_passed;
const char *g_tests_only = NULL;
int cr_test_expects_failure(const char *name) { (void)name; return 0; }
int g_tests_leaked_windows;
int cr_test_hide_leftover_windows(char *report, size_t size) { (void)report; (void)size; return 0; }
#endif

/* ---- helpers ---- */

static long g_mutations;  /* inputs parsed by the robustness tests */

static uint8_t *read_file(const char *path, size_t *n) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        return NULL;
    }
    fseek(f, 0, SEEK_END);
    long len = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *b = malloc(len > 0 ? (size_t)len : 1);
    if (!b || (len > 0 && fread(b, 1, (size_t)len, f) != (size_t)len)) {
        free(b);
        fclose(f);
        return NULL;
    }
    fclose(f);
    *n = (size_t)len;
    return b;
}

/* The invariants of any successfully parsed icon */
static int icon_invariants_ok(const pdficon_t *ic) {
    if (!(ic->width > 0 && ic->height > 0) || !isfinite(ic->width) || !isfinite(ic->height)) {
        return 0;
    }
    for (uint32_t i = 0; i < ic->npaths; i++) {
        const pdficon_path *p = &ic->paths[i];
        if ((size_t)p->first_seg + p->nsegs > ic->nsegs || !(p->fill || p->stroke) || p->clip < -1 ||
            p->clip >= (int32_t)ic->nclips || p->ndash > PDFICON_MAX_DASH) {
            return 0;
        }
        for (int k = 0; k < 4; k++) {
            if (!(p->fill_rgba[k] >= 0 && p->fill_rgba[k] <= 1) || !(p->stroke_rgba[k] >= 0 && p->stroke_rgba[k] <= 1)) {
                return 0;
            }
        }
    }
    for (uint32_t i = 0; i < ic->nclips; i++) {
        const pdficon_clip *c = &ic->clips[i];
        if ((size_t)c->first_seg + c->nsegs > ic->nsegs || c->parent < -1 || c->parent >= (int32_t)i) {
            return 0;
        }
    }
    for (uint32_t i = 0; i < ic->nsegs; i++) {
        if (ic->segs[i].type > PDFICON_SEG_CLOSE) {
            return 0;
        }
        for (int k = 0; k < 6; k++) {
            if (!isfinite(ic->segs[i].x[k])) {
                return 0;
            }
        }
    }
    return 1;
}

/* Parses, checks the invariants, frees; returns the status, or -1 if an invariant is broken */
static int parse_and_check(const uint8_t *buf, size_t len) {
    pdficon_t *ic = NULL;
    pdficon_status st = pdficon_parse(buf, len, &ic);
    g_mutations++;
    if (st != PDFICON_OK) {
        return ic == NULL ? (int)st : -1;
    }
    int ok = icon_invariants_ok(ic);
    pdficon_free(ic);
    return ok ? 0 : -1;
}

/* ---- a builder of small PDFs ---- */

typedef struct {
    char *b;
    size_t n, cap;
    size_t off[32];
    int maxnum;
} PB;

static void pb_put(PB *p, const void *d, size_t n) {
    if (p->n + n + 1 > p->cap) {
        p->cap = (p->n + n + 1) * 2;
        p->b = realloc(p->b, p->cap);
    }
    memcpy(p->b + p->n, d, n);
    p->n += n;
}

static void pb_printf(PB *p, const char *fmt, ...) {
    va_list ap, ap2;
    va_start(ap, fmt);
    va_copy(ap2, ap);
    int n = vsnprintf(NULL, 0, fmt, ap);
    va_end(ap);
    char *tmp = malloc((size_t)n + 1);
    vsnprintf(tmp, (size_t)n + 1, fmt, ap2);
    va_end(ap2);
    pb_put(p, tmp, (size_t)n);
    free(tmp);
}

static void pb_start(PB *p) {
    memset(p, 0, sizeof(*p));
    pb_printf(p, "%%PDF-1.4\n%%\xE2\xE3\xCF\xD3\n");
}

static void pb_obj(PB *p, int num, const char *body) {
    p->off[num] = p->n;
    if (num > p->maxnum) p->maxnum = num;
    pb_printf(p, "%d 0 obj\n%s\nendobj\n", num, body);
}

/* length_ref > 0: "/Length N 0 R" (the caller adds that object later), else the direct length */
static void pb_stream(PB *p, int num, const char *dict, const void *data, size_t len, int length_ref) {
    p->off[num] = p->n;
    if (num > p->maxnum) p->maxnum = num;
    if (length_ref > 0) {
        pb_printf(p, "%d 0 obj\n<< %s /Length %d 0 R >>\nstream\n", num, dict, length_ref);
    } else {
        pb_printf(p, "%d 0 obj\n<< %s /Length %zu >>\nstream\n", num, dict, len);
    }
    pb_put(p, data, len);
    pb_printf(p, "\nendstream\nendobj\n");
}

/* mode 0: correct; 1: all offsets wrong; 2: no xref table and no trailer; 3: xref table fine, startxref wrong */
static void pb_finish(PB *p, int mode) {
    size_t xref = p->n;
    if (mode != 2) {
        pb_printf(p, "xref\n0 %d\n0000000000 65535 f \n", p->maxnum + 1);
        for (int i = 1; i <= p->maxnum; i++) {
            if (p->off[i]) {
                pb_printf(p, "%010zu 00000 n \n", p->off[i] + (mode == 1 ? 7 : 0));
            } else {
                pb_printf(p, "0000000000 65535 f \n");
            }
        }
        pb_printf(p, "trailer\n<< /Size %d /Root 1 0 R >>\n", p->maxnum + 1);
    }
    pb_printf(p, "startxref\n%zu\n%%%%EOF\n", mode == 3 ? (size_t)5 : xref);
}

static void pb_free(PB *p) {
    free(p->b);
    memset(p, 0, sizeof(*p));
}

/* Objects 1 to 4: catalog, pages (with the media box), page (resources, extra entries) and the content stream */
static void std_doc(PB *p, const char *box, const char *page_extra, const char *resources, const char *content) {
    pb_start(p);
    pb_obj(p, 1, "<< /Type /Catalog /Pages 2 0 R >>");
    char tmp[1024];
    snprintf(tmp, sizeof(tmp), "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [%s] >>", box);
    pb_obj(p, 2, tmp);
    snprintf(tmp, sizeof(tmp), "<< /Type /Page /Parent 2 0 R /Resources << %s >> %s /Contents 4 0 R >>", resources,
             page_extra);
    pb_obj(p, 3, tmp);
    pb_stream(p, 4, "", content, strlen(content), 0);
}

/* A complete small PDF with the content, parsed; NULL on failure */
static pdficon_t *parse_content(const char *box, const char *resources, const char *content, pdficon_status *st) {
    PB p;
    std_doc(&p, box, "", resources, content);
    pb_finish(&p, 0);
    pdficon_t *ic = NULL;
    pdficon_status s = pdficon_parse((const uint8_t *)p.b, p.n, &ic);
    if (st) *st = s;
    pb_free(&p);
    return ic;
}

#define SEG(ic, path, i) ((ic)->segs[(ic)->paths[path].first_seg + (i)])

#define ASSERT_SEG(ic, path, i, t, x0, y0) do { \
    ASSERT_EQ(SEG(ic, path, i).type, t); \
    ASSERT_DOUBLE_EQ(SEG(ic, path, i).x[0], x0, 1e-6); \
    ASSERT_DOUBLE_EQ(SEG(ic, path, i).x[1], y0, 1e-6); \
} while (0)

/* ---- (a) the 17 icons ---- */

typedef struct {
    const char *name;
    double w, h;
    unsigned paths, segs, clips;
} IconExp;

static const IconExp g_icons[] = {
    { "btnBrowseTemplate", 12, 10, 1, 8, 0 },
    { "btnKeyboardTemplate", 24.94, 15.44, 16, 176, 0 },
    { "btnduplicateTemplate", 26, 26, 1, 10, 0 },
    { "btnnextTemplate", 74.47, 74.65, 1, 14, 0 },
    { "btnpauseTemplate", 74.47, 74.65, 1, 11, 0 },
    { "btnplayTemplate", 74.47, 74.65, 1, 5, 0 },
    { "btnprevTemplate", 74.47, 74.65, 1, 14, 0 },
    { "btnstopTemplate", 74.47, 74.65, 1, 5, 0 },
    { "bufferingTemplate", 74.47, 74.65, 1, 16, 0 },
    { "iconAppearanceTemplate", 72, 72.6, 5, 26, 0 },
    { "iconDSPTemplate", 72, 72, 2, 21, 0 },
    { "iconGUISettingsTemplate", 72, 72, 9, 55, 0 },
    { "iconLibraryTemplate", 72, 72, 1, 14, 0 },
    { "iconNetworkTemplate", 72, 72, 6, 41, 0 },
    { "iconPlaybackTemplate", 72, 72, 2, 12, 0 },
    { "iconPluginsTemplate", 72, 72, 1, 27, 0 },
    { "iconSoundTemplate", 50.06, 50.22, 2, 14, 0 },
};
#define ICON_COUNT (sizeof(g_icons) / sizeof(g_icons[0]))

static const char *icons_dir(void) {
    return pdficon_test_images_dir();
}

static uint8_t *load_icon(const char *name, size_t *n) {
    char path[1300];
    snprintf(path, sizeof(path), "%s/%s.pdf", icons_dir(), name);
    return read_file(path, n);
}

/* The icon tests fail, not skip, when the directory of the images is missing (pdficon_test_dir.h); the lookup and its
   message are checked here with bogus directories, as the macro itself would fail this very test */
static void test_pdf_icon_directory_lookup_reports_a_missing_directory(void) {
    char dir[1024];
    char msg[600];
    ASSERT_TRUE(!pdficon_test_find_dir("/nonexistent-pdficon-dir", "/nonexistent-pdficon-too", dir, sizeof(dir)));
    ASSERT_TRUE(!pdficon_test_find_dir(NULL, NULL, dir, sizeof(dir)));
    ASSERT_TRUE(!pdficon_test_find_dir("", "", dir, sizeof(dir)));
    pdficon_test_missing_message("/nonexistent-pdficon-dir", PDFICON_TEST_DEFAULT_DIR, msg, sizeof(msg));
    ASSERT_TRUE(strstr(msg, "missing") != NULL);
    ASSERT_TRUE(strstr(msg, "/nonexistent-pdficon-dir") != NULL);
    ASSERT_TRUE(strstr(msg, PDFICON_TEST_DEFAULT_DIR) != NULL);
    /* the real directory is found, also as the second candidate after a bogus first one */
    const char *real = icons_dir();
    ASSERT_ICON_DIR(real);
    ASSERT_TRUE(pdficon_test_find_dir("/nonexistent-pdficon-dir", real, dir, sizeof(dir)));
    ASSERT_TRUE(strcmp(dir, real) == 0);
    ASSERT_TRUE(pdficon_test_find_dir(real, "/nonexistent-pdficon-dir", dir, sizeof(dir)));
    /* a small buffer does not overflow and does not count as found */
    char tiny[4];
    ASSERT_TRUE(!pdficon_test_find_dir(real, NULL, tiny, sizeof(tiny)));
}

static void test_pdf_icons_parse_with_the_expected_structure(void) {
    ASSERT_ICON_DIR(icons_dir());
    for (size_t i = 0; i < ICON_COUNT; i++) {
        const IconExp *e = &g_icons[i];
        size_t n;
        uint8_t *buf = load_icon(e->name, &n);
        if (!buf) {
            fprintf(stderr, "  cannot read %s\n", e->name);
        }
        ASSERT_TRUE(buf != NULL);
        pdficon_t *ic = NULL;
        pdficon_status st = pdficon_parse(buf, n, &ic);
        free(buf);
        if (st != PDFICON_OK) {
            fprintf(stderr, "  %s: %s\n", e->name, pdficon_status_string(st));
        }
        ASSERT_EQ(st, PDFICON_OK);
        int bad = 0;
        if (fabs(ic->width - e->w) > 0.01 || fabs(ic->height - e->h) > 0.01 || ic->npaths != e->paths ||
            ic->nsegs != e->segs || ic->nclips != e->clips || ic->ignored_text != 0 ||
            ic->ignored_operators != 0 || ic->ignored_resources != 0 || !ic->is_monochrome_black ||
            !icon_invariants_ok(ic)) {
            fprintf(stderr, "  %s: %.3fx%.3f paths %u segs %u clips %u text %u ops %u res %u mono %d\n", e->name,
                    ic->width, ic->height, ic->npaths, ic->nsegs, ic->nclips, ic->ignored_text,
                    ic->ignored_operators, ic->ignored_resources, ic->is_monochrome_black);
            bad = 1;
        }
        pdficon_free(ic);
        ASSERT_EQ(bad, 0);
    }
}

/* No icon relies on text, which is not drawn (a text only page: test_pdf_text_only_page_is_blank_not_an_error) */
static void test_pdf_every_icon_has_geometry_and_no_text(void) {
    ASSERT_ICON_DIR(icons_dir());
    for (size_t i = 0; i < ICON_COUNT; i++) {
        size_t n;
        uint8_t *buf = load_icon(g_icons[i].name, &n);
        ASSERT_TRUE(buf != NULL);
        pdficon_t *ic = NULL;
        ASSERT_EQ(pdficon_parse(buf, n, &ic), PDFICON_OK);
        free(buf);
        ASSERT_TRUE(ic->npaths > 0);
        ASSERT_EQ(ic->ignored_text, 0);
        pdficon_free(ic);
    }
}

/* A new PDF in the directory must be added to the table above */
static void test_pdf_icon_table_lists_every_pdf_in_the_directory(void) {
    ASSERT_ICON_DIR(icons_dir());
    DIR *d = opendir(icons_dir());
    ASSERT_TRUE(d != NULL);
    unsigned count = 0;
    struct dirent *e;
    while ((e = readdir(d))) {
        size_t l = strlen(e->d_name);
        if (l > 4 && e->d_name[0] != '.' && strcmp(e->d_name + l - 4, ".pdf") == 0) {
            count++;
            int known = 0;
            for (size_t i = 0; i < ICON_COUNT; i++) {
                known |= strlen(g_icons[i].name) + 4 == l && strncmp(g_icons[i].name, e->d_name, l - 4) == 0;
            }
            if (!known) {
                fprintf(stderr, "  %s is not in the table\n", e->d_name);
            }
            ASSERT_TRUE(known);
        }
    }
    closedir(d);
    ASSERT_EQ(count, ICON_COUNT);
}

static void test_pdf_keyboard_icon_outline_and_keys(void) {
    ASSERT_ICON_DIR(icons_dir());
    size_t n;
    uint8_t *buf = load_icon("btnKeyboardTemplate", &n);
    ASSERT_TRUE(buf != NULL);
    pdficon_t *ic = NULL;
    ASSERT_EQ(pdficon_parse(buf, n, &ic), PDFICON_OK);
    free(buf);
    /* a stroked outline and 15 filled keys, all opaque and unclipped */
    ASSERT_EQ(ic->npaths, 16);
    ASSERT_TRUE(ic->paths[0].stroke && !ic->paths[0].fill);
    ASSERT_DOUBLE_EQ(ic->paths[0].line_width, 1.8, 1e-6);
    for (int i = 1; i < 16; i++) {
        ASSERT_TRUE(ic->paths[i].fill && !ic->paths[i].stroke);
        ASSERT_DOUBLE_EQ(ic->paths[i].fill_rgba[3], 1, 1e-6);
        ASSERT_EQ(ic->paths[i].clip, -1);
    }
    ASSERT_EQ(ic->nclips, 0);
    pdficon_free(ic);
}

/* A keycap filled with ca 0.85, and a form XObject (BBox clip + W n) painted with ca 0: no paths from it, two clips */
static void test_pdf_alpha_and_clips_of_an_invisible_form(void) {
    PB p;
    const char *form = "0 0 10 10 re W n 0 0 5 5 re f";
    std_doc(&p, "0 0 10 10", "", "/ExtGState << /G0 << /ca 0.85 >> /G1 << /ca 0 >> >> /XObject << /Fm0 5 0 R >>",
            "/G0 gs 1 1 8 8 re f /G1 gs /Fm0 Do");
    pb_stream(&p, 5, "/Type /XObject /Subtype /Form /BBox [0 0 10 10]", form, strlen(form), 0);
    pb_finish(&p, 0);
    pdficon_t *ic = NULL;
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    pb_free(&p);
    ASSERT_EQ(ic->npaths, 1);
    ASSERT_TRUE(ic->paths[0].fill && !ic->paths[0].stroke);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[3], 0.85, 1e-6);
    ASSERT_EQ(ic->paths[0].clip, -1);
    ASSERT_EQ(ic->nclips, 2);
    ASSERT_EQ(ic->clips[0].parent, -1);
    ASSERT_EQ(ic->clips[1].parent, 0);
    pdficon_free(ic);
}

static void test_pdf_stroked_icons_have_widths(void) {
    ASSERT_ICON_DIR(icons_dir());
    size_t n;
    uint8_t *buf = load_icon("btnduplicateTemplate", &n);
    ASSERT_TRUE(buf != NULL);
    pdficon_t *ic = NULL;
    ASSERT_EQ(pdficon_parse(buf, n, &ic), PDFICON_OK);
    free(buf);
    ASSERT_EQ(ic->npaths, 1);
    ASSERT_TRUE(ic->paths[0].stroke && !ic->paths[0].fill);
    ASSERT_DOUBLE_EQ(ic->paths[0].line_width, 1.8, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[0].miter_limit, 4, 1e-6);
    pdficon_free(ic);
}

/* ---- golden dumps ---- */

static const char *g_golden_icons[] = { "btnstopTemplate", "btnduplicateTemplate", "iconAppearanceTemplate" };

static void test_pdf_golden_dump_of_three_icons(void) {
    ASSERT_ICON_DIR(icons_dir());
    const char *data = getenv("PDFICON_DATA_DIR");
    if (!data) data = "tests/data/pdficon";
    int update = getenv("PDFICON_UPDATE_GOLDEN") != NULL;
    for (size_t i = 0; i < 3; i++) {
        size_t n;
        uint8_t *buf = load_icon(g_golden_icons[i], &n);
        ASSERT_TRUE(buf != NULL);
        pdficon_t *ic = NULL;
        ASSERT_EQ(pdficon_parse(buf, n, &ic), PDFICON_OK);
        free(buf);
        char *dump = NULL;
        size_t dumplen = 0;
        FILE *mem = open_memstream(&dump, &dumplen);
        ASSERT_TRUE(mem != NULL);
        pdficon_dump(ic, mem);
        fclose(mem);
        pdficon_free(ic);
        char path[1300];
        snprintf(path, sizeof(path), "%s/%s.txt", data, g_golden_icons[i]);
        if (update) {
            FILE *f = fopen(path, "wb");
            ASSERT_TRUE(f != NULL);
            fwrite(dump, 1, dumplen, f);
            fclose(f);
        }
        size_t gl;
        uint8_t *golden = read_file(path, &gl);
        if (!golden) {
            fprintf(stderr, "  missing golden file %s\n", path);
        }
        ASSERT_TRUE(golden != NULL);
        int same = gl == dumplen && memcmp(golden, dump, gl) == 0;
        if (!same) {
            fprintf(stderr, "  the dump of %s differs from %s (PDFICON_UPDATE_GOLDEN=1 rewrites it)\n",
                    g_golden_icons[i], path);
        }
        free(golden);
        free(dump);
        ASSERT_TRUE(same);
    }
}

/* ---- (b) hand written PDFs ---- */

static void test_pdf_rectangle_fill(void) {
    pdficon_status st;
    pdficon_t *ic = parse_content("0 0 100 200", "", "0 0 1 rg 10 20 30 40 re f", &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_DOUBLE_EQ(ic->width, 100, 1e-9);
    ASSERT_DOUBLE_EQ(ic->height, 200, 1e-9);
    ASSERT_EQ(ic->npaths, 1);
    ASSERT_EQ(ic->nclips, 0);
    ASSERT_EQ(ic->paths[0].nsegs, 5);
    ASSERT_TRUE(ic->paths[0].fill && !ic->paths[0].stroke && !ic->paths[0].even_odd);
    ASSERT_EQ(ic->paths[0].clip, -1);
    ASSERT_SEG(ic, 0, 0, PDFICON_SEG_MOVE, 10, 20);
    ASSERT_SEG(ic, 0, 1, PDFICON_SEG_LINE, 40, 20);
    ASSERT_SEG(ic, 0, 2, PDFICON_SEG_LINE, 40, 60);
    ASSERT_SEG(ic, 0, 3, PDFICON_SEG_LINE, 10, 60);
    ASSERT_EQ(SEG(ic, 0, 4).type, PDFICON_SEG_CLOSE);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[0], 0, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[2], 1, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[3], 1, 1e-6);
    ASSERT_EQ(ic->is_monochrome_black, 0);
    ASSERT_EQ(ic->ignored_operators, 0);
    pdficon_free(ic);
}

static void test_pdf_stroked_curve_with_matrix_dash_and_caps(void) {
    pdficon_status st;
    pdficon_t *ic = parse_content("0 0 200 200", "",
                                  "2 0 0 2 0 0 cm 2 w 1 J 1 j 4 M [3 1] 2 d 0 1 0 RG 10 10 m 20 50 60 50 70 10 c S", &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->npaths, 1);
    const pdficon_path *p = &ic->paths[0];
    ASSERT_TRUE(p->stroke && !p->fill);
    ASSERT_EQ(p->nsegs, 2);
    ASSERT_SEG(ic, 0, 0, PDFICON_SEG_MOVE, 20, 20);
    ASSERT_EQ(SEG(ic, 0, 1).type, PDFICON_SEG_CURVE);
    ASSERT_DOUBLE_EQ(SEG(ic, 0, 1).x[0], 40, 1e-9);
    ASSERT_DOUBLE_EQ(SEG(ic, 0, 1).x[1], 100, 1e-9);
    ASSERT_DOUBLE_EQ(SEG(ic, 0, 1).x[2], 120, 1e-9);
    ASSERT_DOUBLE_EQ(SEG(ic, 0, 1).x[3], 100, 1e-9);
    ASSERT_DOUBLE_EQ(SEG(ic, 0, 1).x[4], 140, 1e-9);
    ASSERT_DOUBLE_EQ(SEG(ic, 0, 1).x[5], 20, 1e-9);
    ASSERT_DOUBLE_EQ(p->line_width, 4, 1e-9);   /* 2 * the CTM scale */
    ASSERT_EQ(p->cap, PDFICON_CAP_ROUND);
    ASSERT_EQ(p->join, PDFICON_JOIN_ROUND);
    ASSERT_DOUBLE_EQ(p->miter_limit, 4, 1e-9);  /* a ratio: not scaled */
    ASSERT_EQ(p->ndash, 2);
    ASSERT_DOUBLE_EQ(p->dash[0], 6, 1e-9);
    ASSERT_DOUBLE_EQ(p->dash[1], 2, 1e-9);
    ASSERT_DOUBLE_EQ(p->dash_phase, 4, 1e-9);
    ASSERT_DOUBLE_EQ(p->stroke_rgba[1], 1, 1e-6);
    pdficon_free(ic);
}

static void test_pdf_clip_and_nested_clips(void) {
    pdficon_status st;
    pdficon_t *ic = parse_content("0 0 100 100", "",
                                  "q 10 10 50 50 re W n 0 0 100 100 re f Q 0 0 5 5 re f "
                                  "q 0 0 80 80 re W n q 10 10 20 20 re W* n 1 1 1 1 re f Q 2 2 2 2 re f Q",
                                  &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->nclips, 3);
    ASSERT_EQ(ic->npaths, 4);
    ASSERT_EQ(ic->paths[0].clip, 0);
    ASSERT_EQ(ic->paths[1].clip, -1);
    ASSERT_EQ(ic->paths[2].clip, 2);
    ASSERT_EQ(ic->paths[3].clip, 1);
    ASSERT_EQ(ic->clips[0].parent, -1);
    ASSERT_EQ(ic->clips[1].parent, -1);
    ASSERT_EQ(ic->clips[2].parent, 1);
    ASSERT_EQ(ic->clips[0].even_odd, 0);
    ASSERT_EQ(ic->clips[2].even_odd, 1);
    ASSERT_EQ(ic->clips[0].nsegs, 5);
    ASSERT_DOUBLE_EQ(ic->segs[ic->clips[0].first_seg].x[0], 10, 1e-9);
    pdficon_free(ic);
}

static void test_pdf_empty_clip_clips_everything(void) {
    pdficon_status st;
    pdficon_t *ic = parse_content("0 0 10 10", "", "W n 0 0 5 5 re f", &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->nclips, 1);
    ASSERT_EQ(ic->clips[0].nsegs, 0);
    ASSERT_EQ(ic->paths[0].clip, 0);
    pdficon_free(ic);
}

static void test_pdf_colours(void) {
    pdficon_status st;
    pdficon_t *ic = parse_content(
        "0 0 100 100", "/ColorSpace << /CS0 [/ICCBased 5 0 R] /CS1 [/CalRGB << /WhitePoint [1 1 1] >>] >>",
        "0.5 g 0 0 1 1 re f 1 0 0 rg 0 0 1 1 re f 0 0 0 1 k 0 0 1 1 re f 1 0 0 0 k 0 0 1 1 re f "
        "0 0 1 RG 3 w 0 0 1 1 re S /CS0 cs 0.25 0.5 0.75 sc 0 0 1 1 re f /CS1 cs 1 0 1 sc 0 0 1 1 re f "
        "0.2 0.4 0.6 0.2 k 0 0 1 1 re f",
        &st);
    /* object 5 does not exist in this PDF: ICCBased without a readable /N is an unsupported colour space */
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->npaths, 7);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[0], 0.5, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[2], 0.5, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[1].fill_rgba[0], 1, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[1].fill_rgba[1], 0, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[2].fill_rgba[0], 0, 1e-6);  /* CMYK black */
    ASSERT_DOUBLE_EQ(ic->paths[2].fill_rgba[1], 0, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[3].fill_rgba[0], 0, 1e-6);  /* cyan */
    ASSERT_DOUBLE_EQ(ic->paths[3].fill_rgba[1], 1, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[3].fill_rgba[2], 1, 1e-6);
    ASSERT_TRUE(ic->paths[4].stroke && !ic->paths[4].fill);
    ASSERT_DOUBLE_EQ(ic->paths[4].stroke_rgba[2], 1, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[4].line_width, 3, 1e-9);
    /* the path with the unreadable ICCBased space is skipped (and counted); CalRGB is RGB */
    ASSERT_DOUBLE_EQ(ic->paths[5].fill_rgba[0], 1, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[5].fill_rgba[1], 0, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[5].fill_rgba[2], 1, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[6].fill_rgba[0], 0.8 * 0.8, 1e-5);
    ASSERT_DOUBLE_EQ(ic->paths[6].fill_rgba[1], 0.6 * 0.8, 1e-5);
    ASSERT_DOUBLE_EQ(ic->paths[6].fill_rgba[2], 0.4 * 0.8, 1e-5);
    ASSERT_EQ(ic->ignored_resources, 2);  /* the colour space selected + the fill which was skipped */
    ASSERT_EQ(ic->is_monochrome_black, 0);
    pdficon_free(ic);
}

static void test_pdf_iccbased_uses_n(void) {
    PB p;
    std_doc(&p, "0 0 10 10", "", "/ColorSpace << /CS0 [/ICCBased 5 0 R] /CS1 [/ICCBased 6 0 R] >>",
            "/CS0 cs 1 0 0 sc 0 0 1 1 re f /CS1 cs 0 1 0 0 sc 0 0 1 1 re f /CS0 cs 0 0 0 sc 0 0 1 1 re f");
    pb_stream(&p, 5, "/N 3", "xxxx", 4, 0);
    pb_stream(&p, 6, "/N 4", "xxxx", 4, 0);
    pb_finish(&p, 0);
    pdficon_t *ic = NULL;
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    pb_free(&p);
    ASSERT_EQ(ic->npaths, 3);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[0], 1, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[1], 0, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[1].fill_rgba[0], 1, 1e-6);  /* CMYK 0 1 0 0 = magenta... (1, 0, 1) */
    ASSERT_DOUBLE_EQ(ic->paths[1].fill_rgba[1], 0, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[1].fill_rgba[2], 1, 1e-6);
    ASSERT_EQ(ic->ignored_resources, 0);
    pdficon_free(ic);
}

static void test_pdf_black_images_are_monochrome(void) {
    pdficon_status st;
    pdficon_t *ic = parse_content("0 0 10 10", "/ExtGState << /G0 << /ca 0.5 >> >>",
                                  "/G0 gs 0 g 0 0 1 1 re f 0 0 0 rg 0 0 0 1 k 2 2 1 1 re f 0 G 1 w 3 3 1 1 re S", &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->npaths, 3);
    ASSERT_EQ(ic->is_monochrome_black, 1);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[3], 0.5, 1e-6);
    pdficon_free(ic);
    ic = parse_content("0 0 10 10", "", "0 g 0 0 1 1 re f 0.2 g 2 2 1 1 re f", &st);
    ASSERT_EQ(ic->is_monochrome_black, 0);
    pdficon_free(ic);
}

static void test_pdf_alpha_from_extgstate(void) {
    pdficon_status st;
    pdficon_t *ic = parse_content("0 0 10 10", "/ExtGState << /G0 << /ca 0.5 /CA 0.25 >> /G1 << /ca 0 >> >>",
                                  "/G0 gs 1 0 0 rg 0 0 1 RG 0 0 4 4 re B /G1 gs 5 5 1 1 re f 6 6 1 1 re B", &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->npaths, 2);
    ASSERT_TRUE(ic->paths[0].fill && ic->paths[0].stroke);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[3], 0.5, 1e-6);
    ASSERT_DOUBLE_EQ(ic->paths[0].stroke_rgba[3], 0.25, 1e-6);
    /* ca 0: the fill is dropped; B keeps the stroke (CA is still 0.25) */
    ASSERT_TRUE(!ic->paths[1].fill && ic->paths[1].stroke);
    pdficon_free(ic);
}

static void test_pdf_form_xobject(void) {
    PB p;
    std_doc(&p, "0 0 100 100", "", "/XObject << /Fm0 5 0 R >>", "q 2 0 0 2 0 0 cm 1 0 0 rg /Fm0 Do Q 0 0 1 1 re f");
    pb_stream(&p, 5, "/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Matrix [1 0 0 1 5 5]", "0 0 10 10 re f", 14, 0);
    pb_finish(&p, 0);
    pdficon_t *ic = NULL;
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    pb_free(&p);
    ASSERT_EQ(ic->npaths, 2);
    ASSERT_EQ(ic->nclips, 1);
    ASSERT_EQ(ic->clips[0].nsegs, 5);
    ASSERT_DOUBLE_EQ(ic->segs[ic->clips[0].first_seg].x[0], 10, 1e-9);  /* (0,0) -> matrix (5,5) -> cm (10,10) */
    ASSERT_DOUBLE_EQ(ic->segs[ic->clips[0].first_seg + 2].x[0], 30, 1e-9);
    ASSERT_EQ(ic->paths[0].clip, 0);
    ASSERT_SEG(ic, 0, 0, PDFICON_SEG_MOVE, 10, 10);
    ASSERT_SEG(ic, 0, 2, PDFICON_SEG_LINE, 30, 30);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[0], 1, 1e-6);
    ASSERT_EQ(ic->paths[1].clip, -1);                        /* the form's clip and matrix ended with the form */
    ASSERT_SEG(ic, 1, 2, PDFICON_SEG_LINE, 1, 1);
    pdficon_free(ic);
}

static void test_pdf_cyclic_form_is_bounded(void) {
    PB p;
    std_doc(&p, "0 0 100 100", "", "/XObject << /Fm0 5 0 R >>", "/Fm0 Do 0 0 1 1 re f");
    pb_stream(&p, 5, "/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Resources << /XObject << /Fm0 5 0 R >> >>",
              "0 0 2 2 re f /Fm0 Do /Fm0 Do /Fm0 Do", 36, 0);
    pb_finish(&p, 0);
    pdficon_t *ic = NULL;
    pdficon_status st = pdficon_parse((const uint8_t *)p.b, p.n, &ic);
    pb_free(&p);
    ASSERT_TRUE(st == PDFICON_OK || st == PDFICON_ERR_LIMIT);
    if (st == PDFICON_OK) {
        ASSERT_TRUE(ic->npaths > 1);
        ASSERT_TRUE(icon_invariants_ok(ic));
        pdficon_free(ic);
    }
}

static void test_pdf_indirect_length(void) {
    PB p;
    pb_start(&p);
    pb_obj(&p, 1, "<< /Type /Catalog /Pages 2 0 R >>");
    pb_obj(&p, 2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 20 20] >>");
    pb_obj(&p, 3, "<< /Type /Page /Parent 2 0 R /Resources << >> /Contents 4 0 R >>");
    pb_stream(&p, 4, "", "0 0 5 5 re f", 12, 5);
    pb_obj(&p, 5, "12");
    pb_finish(&p, 0);
    pdficon_t *ic = NULL;
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    ASSERT_EQ(ic->npaths, 1);
    pdficon_free(ic);
    /* a wrong /Length: the reader finds endstream */
    char *bad = strstr(p.b, "/Length 5 0 R");
    ASSERT_TRUE(bad != NULL);
    memcpy(bad, "/Length 999  ", 13);
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    ASSERT_EQ(ic->npaths, 1);
    pdficon_free(ic);
    pb_free(&p);
}

static void test_pdf_flate_content_stream(void) {
    const char *content = "1 0 0 rg 2 2 6 6 re f";
    size_t cl = strlen(content);
    uint8_t z[256];
    size_t zn = 0;
    z[zn++] = 0x78; z[zn++] = 0x01; z[zn++] = 0x01;
    z[zn++] = (uint8_t)(cl & 255); z[zn++] = (uint8_t)(cl >> 8);
    z[zn++] = (uint8_t)(~cl & 255); z[zn++] = (uint8_t)((~cl >> 8) & 255);
    memcpy(z + zn, content, cl);
    zn += cl;
    uint32_t a = 1, b = 0;
    for (size_t i = 0; i < cl; i++) {
        a = (a + (uint8_t)content[i]) % 65521;
        b = (b + a) % 65521;
    }
    uint32_t ad = (b << 16) | a;
    z[zn++] = (uint8_t)(ad >> 24); z[zn++] = (uint8_t)(ad >> 16); z[zn++] = (uint8_t)(ad >> 8); z[zn++] = (uint8_t)ad;
    PB p;
    pb_start(&p);
    pb_obj(&p, 1, "<< /Type /Catalog /Pages 2 0 R >>");
    pb_obj(&p, 2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 10 10] >>");
    pb_obj(&p, 3, "<< /Type /Page /Parent 2 0 R /Resources << >> /Contents 4 0 R >>");
    pb_stream(&p, 4, "/Filter /FlateDecode", z, zn, 0);
    pb_finish(&p, 0);
    pdficon_t *ic = NULL;
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    ASSERT_EQ(ic->npaths, 1);
    ASSERT_DOUBLE_EQ(ic->paths[0].fill_rgba[0], 1, 1e-6);
    ASSERT_EQ(ic->ignored_resources, 0);
    pdficon_free(ic);
    /* a stream with an unknown filter is skipped: no contents at all is an error */
    char *f = strstr(p.b, "/FlateDecode");
    ASSERT_TRUE(f != NULL);
    memcpy(f, "/LZWDecode  ", 12);
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_ERR_NOPAGE);
    pb_free(&p);
}

static void test_pdf_unknown_operators_and_unsupported_constructs_are_ignored(void) {
    pdficon_status st;
    pdficon_t *ic = parse_content(
        "0 0 100 100", "/Pattern << /P0 << >> >> /Shading << /S0 << >> >> /XObject << /Im0 << >> >>",
        "foo 1 2 bar 0 0 10 10 re f 1 2 3 baz BT /F1 12 Tf 10 10 Td (x) Tj [(a) -10 (b)] TJ ET "
        "/S0 sh /Im0 Do BI /W 1 /H 1 /BPC 8 /CS /G ID \x01 EI 20 20 5 5 re f /Pattern cs /P0 scn 0 0 9 9 re f "
        "/DeviceN cs 0 0 9 9 re f 1 2 re f 0 0 l q q Q Q Q Q Q 0 g 5 5 6 6 re f",
        &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->npaths, 3);
    ASSERT_SEG(ic, 0, 0, PDFICON_SEG_MOVE, 0, 0);
    ASSERT_SEG(ic, 1, 0, PDFICON_SEG_MOVE, 20, 20);
    ASSERT_SEG(ic, 2, 0, PDFICON_SEG_MOVE, 5, 5);
    ASSERT_EQ(ic->ignored_text, 2);
    ASSERT_TRUE(ic->ignored_operators >= 4);   /* foo bar baz, the bad l, ... */
    ASSERT_TRUE(ic->ignored_resources >= 4);   /* sh, image, inline image, pattern fill, DeviceN fill */
    pdficon_free(ic);
}

static void test_pdf_text_only_page_is_blank_not_an_error(void) {
    pdficon_status st;
    pdficon_t *ic = parse_content("0 0 72 72", "", "q BT /TT2 1 Tf 94 0 0 -94 0 0 Tm (!) Tj ET Q", &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->npaths, 0);
    ASSERT_EQ(ic->ignored_text, 1);
    ASSERT_EQ(ic->is_monochrome_black, 1);
    pdficon_free(ic);
}

static void test_pdf_fill_rules_close_and_curve_variants(void) {
    pdficon_status st;
    pdficon_t *ic = parse_content("0 0 100 100", "",
                                  "0 0 4 4 re f* 0 0 m 10 0 l 10 10 l s 0 0 m 10 10 l b* 0 0 m 5 5 l B "
                                  "0 0 m 1 2 3 4 v 0 0 m 1 2 3 4 y 0 0 m 1 1 l F",
                                  &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->npaths, 5);  /* f* s b* B, and F which paints the v and y subpaths together */
    ASSERT_TRUE(ic->paths[0].fill && ic->paths[0].even_odd);
    ASSERT_TRUE(ic->paths[1].stroke && !ic->paths[1].fill);
    ASSERT_EQ(SEG(ic, 1, 3).type, PDFICON_SEG_CLOSE);  /* s closes */
    ASSERT_TRUE(ic->paths[2].fill && ic->paths[2].stroke && ic->paths[2].even_odd);
    ASSERT_EQ(SEG(ic, 2, 2).type, PDFICON_SEG_CLOSE);  /* b* closes */
    pdficon_free(ic);
    /* v and y */
    ic = parse_content("0 0 100 100", "", "2 0 0 2 0 0 cm 10 10 m 20 20 30 30 v S 10 10 m 20 20 30 30 y S", &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->npaths, 2);
    ASSERT_DOUBLE_EQ(SEG(ic, 0, 1).x[0], 20, 1e-9);  /* first control point = the current point (20, 20) in page space */
    ASSERT_DOUBLE_EQ(SEG(ic, 0, 1).x[1], 20, 1e-9);
    ASSERT_DOUBLE_EQ(SEG(ic, 0, 1).x[2], 40, 1e-9);
    ASSERT_DOUBLE_EQ(SEG(ic, 1, 1).x[2], 60, 1e-9);  /* second control point = the end point */
    ASSERT_DOUBLE_EQ(SEG(ic, 1, 1).x[4], 60, 1e-9);
    pdficon_free(ic);
}

static void test_pdf_rotate_and_crop_box(void) {
    PB p;
    std_doc(&p, "0 0 100 50", "/Rotate 90", "", "0 0 10 20 re f");
    pb_finish(&p, 0);
    pdficon_t *ic = NULL;
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    pb_free(&p);
    ASSERT_DOUBLE_EQ(ic->width, 50, 1e-9);
    ASSERT_DOUBLE_EQ(ic->height, 100, 1e-9);
    ASSERT_EQ(ic->rotate, 90);
    ASSERT_SEG(ic, 0, 0, PDFICON_SEG_MOVE, 0, 100);  /* the lower left corner goes to the upper left */
    ASSERT_SEG(ic, 0, 1, PDFICON_SEG_LINE, 0, 90);
    ASSERT_SEG(ic, 0, 2, PDFICON_SEG_LINE, 20, 90);
    pdficon_free(ic);

    std_doc(&p, "0 0 100 50", "/Rotate 180", "", "0 0 10 20 re f");
    pb_finish(&p, 0);
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    pb_free(&p);
    ASSERT_DOUBLE_EQ(ic->width, 100, 1e-9);
    ASSERT_SEG(ic, 0, 0, PDFICON_SEG_MOVE, 100, 50);
    pdficon_free(ic);

    std_doc(&p, "0 0 100 50", "/Rotate 270", "", "0 0 10 20 re f");
    pb_finish(&p, 0);
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    pb_free(&p);
    ASSERT_DOUBLE_EQ(ic->height, 100, 1e-9);
    ASSERT_SEG(ic, 0, 0, PDFICON_SEG_MOVE, 50, 0);
    pdficon_free(ic);

    std_doc(&p, "0 0 100 100", "/CropBox [10 10 60 40]", "", "10 10 5 5 re f");
    pb_finish(&p, 0);
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    pb_free(&p);
    ASSERT_DOUBLE_EQ(ic->width, 50, 1e-9);
    ASSERT_DOUBLE_EQ(ic->height, 30, 1e-9);
    ASSERT_SEG(ic, 0, 0, PDFICON_SEG_MOVE, 0, 0);
    pdficon_free(ic);
}

static void test_pdf_damaged_cross_reference_is_rebuilt(void) {
    for (int mode = 1; mode <= 3; mode++) {
        PB p;
        std_doc(&p, "0 0 10 10", "", "", "0 0 5 5 re f");
        pb_finish(&p, mode);
        pdficon_t *ic = NULL;
        pdficon_status st = pdficon_parse((const uint8_t *)p.b, p.n, &ic);
        if (st != PDFICON_OK) {
            fprintf(stderr, "  xref mode %d: %s\n", mode, pdficon_status_string(st));
        }
        ASSERT_EQ(st, PDFICON_OK);
        ASSERT_EQ(ic->npaths, 1);
        pdficon_free(ic);
        pb_free(&p);
    }
}

static void test_pdf_contents_array_is_joined(void) {
    PB p;
    pb_start(&p);
    pb_obj(&p, 1, "<< /Type /Catalog /Pages 2 0 R >>");
    pb_obj(&p, 2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 10 10] >>");
    pb_obj(&p, 3, "<< /Type /Page /Parent 2 0 R /Resources << >> /Contents [4 0 R 5 0 R] >>");
    pb_stream(&p, 4, "", "1 0 0 rg 0 0 1", 14, 0);
    pb_stream(&p, 5, "", "1 re f", 6, 0);
    pb_finish(&p, 0);
    pdficon_t *ic = NULL;
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_OK);
    pb_free(&p);
    ASSERT_EQ(ic->npaths, 1);
    pdficon_free(ic);
}

static void test_pdf_errors(void) {
    pdficon_t *ic = (pdficon_t *)1;
    ASSERT_EQ(pdficon_parse(NULL, 0, &ic), PDFICON_ERR_ARG);
    ASSERT_TRUE(ic == NULL);
    ASSERT_EQ(pdficon_parse((const uint8_t *)"x", 1, NULL), PDFICON_ERR_ARG);
    ASSERT_EQ(pdficon_parse((const uint8_t *)"", 0, &ic), PDFICON_ERR_SYNTAX);
    ASSERT_EQ(pdficon_parse((const uint8_t *)"hello world, no pdf", 19, &ic), PDFICON_ERR_SYNTAX);
    ASSERT_EQ(pdficon_parse((const uint8_t *)"%PDF-1.4\n", 9, &ic), PDFICON_ERR_SYNTAX);
    ASSERT_TRUE(ic == NULL);
    /* no page */
    PB p;
    pb_start(&p);
    pb_obj(&p, 1, "<< /Type /Catalog /Pages 2 0 R >>");
    pb_obj(&p, 2, "<< /Type /Pages /Kids [] /Count 0 >>");
    pb_finish(&p, 0);
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_ERR_NOPAGE);
    pb_free(&p);
    /* a page without /Contents */
    pb_start(&p);
    pb_obj(&p, 1, "<< /Type /Catalog /Pages 2 0 R >>");
    pb_obj(&p, 2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 10 10] >>");
    pb_obj(&p, 3, "<< /Type /Page /Parent 2 0 R >>");
    pb_finish(&p, 0);
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_ERR_NOPAGE);
    pb_free(&p);
    ASSERT_STR_EQ(pdficon_status_string(PDFICON_ERR_NOPAGE), "no page or no page contents");
}

/* ---- (c) robustness ---- */

static uint32_t g_seed = 12345;
static uint32_t rnd(void) {
    g_seed ^= g_seed << 13;
    g_seed ^= g_seed >> 17;
    g_seed ^= g_seed << 5;
    return g_seed;
}

static void test_pdf_robust_truncated_icons(void) {
    ASSERT_ICON_DIR(icons_dir());
    long bad = 0;
    for (size_t i = 0; i < ICON_COUNT; i++) {
        size_t n;
        uint8_t *buf = load_icon(g_icons[i].name, &n);
        ASSERT_TRUE(buf != NULL);
        size_t step = n / 250 + 1;
        for (size_t cut = 0; cut < n; cut += (cut + 80 > n ? 1 : step)) {
            bad += parse_and_check(buf, cut) < 0;
        }
        free(buf);
    }
    ASSERT_EQ(bad, 0);
}

static void test_pdf_robust_byte_flipped_icons(void) {
    ASSERT_ICON_DIR(icons_dir());
    long bad = 0;
    g_seed = 777;
    for (size_t i = 0; i < ICON_COUNT; i++) {
        size_t n;
        uint8_t *buf = load_icon(g_icons[i].name, &n);
        ASSERT_TRUE(buf != NULL);
        uint8_t *m = malloc(n);
        ASSERT_TRUE(m != NULL);
        for (int k = 0; k < 400; k++) {
            memcpy(m, buf, n);
            int flips = 1 + (int)(rnd() % 8);
            for (int f = 0; f < flips; f++) {
                size_t pos = rnd() % n;
                switch (rnd() % 3) {
                case 0: m[pos] ^= (uint8_t)(1u << (rnd() % 8)); break;
                case 1: m[pos] = (uint8_t)rnd(); break;
                default: m[pos] = "0123456789 /<>[]()\n"[rnd() % 19]; break;
                }
            }
            bad += parse_and_check(m, n) < 0;
        }
        free(m);
        free(buf);
    }
    ASSERT_EQ(bad, 0);
}

static const char *g_vocab[] = {
    "0", "1", "-1", "0.5", "12.25", ".5", "-.5", "100", "1e5", "99999999999999999999999999", "-99999999999999999999",
    "0.00000000000000000001", "q", "Q", "cm", "w", "J", "j", "M", "d", "i", "gs", "m", "l", "c", "v", "y", "h", "re",
    "f", "F", "f*", "S", "s", "B", "B*", "b", "b*", "n", "W", "W*", "g", "G", "rg", "RG", "k", "K", "cs", "CS", "sc",
    "SC", "scn", "SCN", "Do", "sh", "BT", "ET", "Tf", "Tj", "TJ", "Tm", "Td", "'", "\"", "BI", "ID", "EI", "BDC",
    "EMC", "unknown", "[", "]", "[1 2]", "[]", "<<", ">>", "<< /A 1 >>", "(", ")", "(str)", "<4142>", "<", ">", "%",
    "/Fm0", "/G0", "/CS0", "/DeviceRGB", "/DeviceCMYK", "/Pattern", "/P0", "/Nope", "R", "obj", "endstream",
};
#define VOCAB_COUNT (sizeof(g_vocab) / sizeof(g_vocab[0]))

static void test_pdf_robust_random_content_streams(void) {
    long bad = 0;
    g_seed = 4242;
    for (int it = 0; it < 4000; it++) {
        char content[4096];
        size_t cn = 0;
        int tokens = 1 + (int)(rnd() % 160);
        for (int t = 0; t < tokens && cn + 120 < sizeof(content); t++) {
            const char *w = g_vocab[rnd() % VOCAB_COUNT];
            size_t wl = strlen(w);
            memcpy(content + cn, w, wl);
            cn += wl;
            content[cn++] = (rnd() % 11 == 0) ? '\n' : ' ';
        }
        content[cn] = 0;
        PB p;
        std_doc(&p, "0 0 50 50", "",
                "/XObject << /Fm0 5 0 R >> /ExtGState << /G0 << /ca 0.5 /CA 0.5 /LW 3 /D [[2 1] 0] /SMask << >> >> >> "
                "/ColorSpace << /CS0 [/ICCBased 6 0 R] >> /Pattern << /P0 << >> >>",
                content);
        pb_stream(&p, 5, "/Type /XObject /Subtype /Form /BBox [0 0 40 40] /Matrix [1 0 0 1 2 2]",
                  "0 0 9 9 re f /Fm0 Do 1 0 0 rg 3 3 4 4 re B", 42, 0);
        pb_stream(&p, 6, "/N 3", "x", 1, 0);
        pb_finish(&p, 0);
        bad += parse_and_check((const uint8_t *)p.b, p.n) < 0;
        pb_free(&p);
    }
    ASSERT_EQ(bad, 0);
}

static void test_pdf_robust_mutated_hand_written_structure(void) {
    long bad = 0;
    g_seed = 99;
    PB p;
    std_doc(&p, "0 0 50 50", "/Rotate 90 /CropBox [1 1 40 40]", "/XObject << /Fm0 5 0 R >> /ExtGState << /G0 << /ca 0.5 >> >>",
            "q /G0 gs 2 0 0 2 0 0 cm /Fm0 Do 0 0 1 rg 1 1 8 8 re W n 0 0 20 20 re f Q 5 5 m 9 9 20 20 30 5 c S");
    pb_stream(&p, 5, "/Type /XObject /Subtype /Form /BBox [0 0 40 40] /Matrix [1 0 0 1 2 2]", "0 0 9 9 re f", 12, 6);
    pb_obj(&p, 6, "12");
    pb_finish(&p, 0);
    uint8_t *m = malloc(p.n);
    for (int k = 0; k < 6000; k++) {
        memcpy(m, p.b, p.n);
        int flips = 1 + (int)(rnd() % 4);
        for (int f = 0; f < flips; f++) {
            size_t pos = rnd() % p.n;
            m[pos] = (rnd() % 2) ? (uint8_t)rnd() : (uint8_t)"0123456789 /<>[]()\nRobjstream"[rnd() % 25];
        }
        size_t len = (k % 5 == 0) ? rnd() % (p.n + 1) : p.n;
        bad += parse_and_check(m, len) < 0;
    }
    free(m);
    pb_free(&p);
    ASSERT_EQ(bad, 0);
}

static void test_pdf_hostile_inputs(void) {
    /* deeply nested q, with the matching Q's missing and in excess */
    size_t big = 400000;
    char *c = malloc(big * 4 + 64);
    ASSERT_TRUE(c != NULL);
    size_t n = 0;
    for (size_t i = 0; i < big / 2; i++) {
        c[n++] = 'q'; c[n++] = ' ';
    }
    memcpy(c + n, "0 0 5 5 re f ", 13);
    n += 13;
    for (size_t i = 0; i < big; i++) {
        c[n++] = 'Q'; c[n++] = ' ';
    }
    c[n] = 0;
    pdficon_status st;
    pdficon_t *ic = parse_content("0 0 10 10", "", c, &st);
    free(c);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_EQ(ic->npaths, 1);
    pdficon_free(ic);

    /* huge numbers and huge matrices: finite or dropped, never a crash */
    ic = parse_content("0 0 10 10", "",
                       "99999999999999999999999999999 0 0 99999999999999999999999 0 0 cm "
                       "99999999999999999999999999999 0 0 99999999999999999999999 0 0 cm "
                       "99999999999999999999999999999 0 0 99999999999999999999999 0 0 cm "
                       "99999999999999999999999999999 0 0 99999999999999999999999 0 0 cm 0 0 99999999999999999999 1 re f "
                       "1 0 0 1 0 0 cm 0 0 0 0 0 0 cm 5 5 1 1 re S 1e300 w",
                       &st);
    ASSERT_EQ(st, PDFICON_OK);
    ASSERT_TRUE(icon_invariants_ok(ic));
    pdficon_free(ic);

    /* a huge media box is refused, a zero one replaced */
    PB p;
    std_doc(&p, "0 0 99999999 99999999", "", "", "0 0 1 1 re f");
    pb_finish(&p, 0);
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_ERR_LIMIT);
    pb_free(&p);

    /* a cyclic page tree and a page which lists its parent */
    pb_start(&p);
    pb_obj(&p, 1, "<< /Type /Catalog /Pages 2 0 R >>");
    pb_obj(&p, 2, "<< /Type /Pages /Kids [2 0 R 3 0 R 2 0 R 2 0 R] /Count 1 >>");
    pb_obj(&p, 3, "<< /Type /Pages /Kids [2 0 R 3 0 R 3 0 R 2 0 R] /Count 1 >>");
    pb_finish(&p, 0);
    ASSERT_EQ(pdficon_parse((const uint8_t *)p.b, p.n, &ic), PDFICON_ERR_NOPAGE);
    pb_free(&p);

    /* the contents stream is the page itself, and a /Length which points at itself */
    pb_start(&p);
    pb_obj(&p, 1, "<< /Type /Catalog /Pages 2 0 R >>");
    pb_obj(&p, 2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 10 10] >>");
    pb_obj(&p, 3, "<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>");
    pb_stream(&p, 4, "", "0 0 1 1 re f", 12, 4);
    pb_finish(&p, 0);
    st = pdficon_parse((const uint8_t *)p.b, p.n, &ic);
    ASSERT_EQ(st, PDFICON_OK);
    pdficon_free(ic);
    pb_free(&p);

    /* deep array / dictionary nesting in the content and in an object */
    char *nest = malloc(500000);
    ASSERT_TRUE(nest != NULL);
    n = 0;
    for (int i = 0; i < 90000; i++) nest[n++] = '[';
    memcpy(nest + n, " 0 0 1 1 re f", 13);
    n += 13;
    nest[n] = 0;
    ic = parse_content("0 0 10 10", "", nest, &st);
    ASSERT_TRUE(st == PDFICON_OK || st == PDFICON_ERR_LIMIT);
    pdficon_free(ic);
    n = 0;
    for (int i = 0; i < 90000; i++) { nest[n++] = '<'; nest[n++] = '<'; nest[n++] = '/'; nest[n++] = 'A'; nest[n++] = ' '; }
    nest[n] = 0;
    pb_start(&p);
    pb_obj(&p, 1, "<< /Type /Catalog /Pages 2 0 R >>");
    pb_obj(&p, 2, nest);
    pb_finish(&p, 0);
    st = pdficon_parse((const uint8_t *)p.b, p.n, &ic);
    ASSERT_TRUE(st != PDFICON_OK);
    pb_free(&p);
    free(nest);
}

void run_pdf_tests(void) {
    RUN_TEST(test_pdf_icons_parse_with_the_expected_structure);
    RUN_TEST(test_pdf_every_icon_has_geometry_and_no_text);
    RUN_TEST(test_pdf_icon_directory_lookup_reports_a_missing_directory);
    RUN_TEST(test_pdf_icon_table_lists_every_pdf_in_the_directory);
    RUN_TEST(test_pdf_keyboard_icon_outline_and_keys);
    RUN_TEST(test_pdf_alpha_and_clips_of_an_invisible_form);
    RUN_TEST(test_pdf_stroked_icons_have_widths);
    RUN_TEST(test_pdf_golden_dump_of_three_icons);
    RUN_TEST(test_pdf_rectangle_fill);
    RUN_TEST(test_pdf_stroked_curve_with_matrix_dash_and_caps);
    RUN_TEST(test_pdf_clip_and_nested_clips);
    RUN_TEST(test_pdf_empty_clip_clips_everything);
    RUN_TEST(test_pdf_colours);
    RUN_TEST(test_pdf_iccbased_uses_n);
    RUN_TEST(test_pdf_black_images_are_monochrome);
    RUN_TEST(test_pdf_alpha_from_extgstate);
    RUN_TEST(test_pdf_form_xobject);
    RUN_TEST(test_pdf_cyclic_form_is_bounded);
    RUN_TEST(test_pdf_indirect_length);
    RUN_TEST(test_pdf_flate_content_stream);
    RUN_TEST(test_pdf_unknown_operators_and_unsupported_constructs_are_ignored);
    RUN_TEST(test_pdf_text_only_page_is_blank_not_an_error);
    RUN_TEST(test_pdf_fill_rules_close_and_curve_variants);
    RUN_TEST(test_pdf_rotate_and_crop_box);
    RUN_TEST(test_pdf_damaged_cross_reference_is_rebuilt);
    RUN_TEST(test_pdf_contents_array_is_joined);
    RUN_TEST(test_pdf_errors);
    long before = g_mutations;
    RUN_TEST(test_pdf_robust_truncated_icons);
    RUN_TEST(test_pdf_robust_byte_flipped_icons);
    RUN_TEST(test_pdf_robust_random_content_streams);
    RUN_TEST(test_pdf_robust_mutated_hand_written_structure);
    RUN_TEST(test_pdf_hostile_inputs);
    printf("pdf robustness: %ld inputs parsed\n", g_mutations - before);
}

#ifdef PDFICON_STANDALONE
int main(void) {
    run_pdf_tests();
    printf("\nSummary: %d/%d tests passed (skipped %d)\n", g_tests_run - g_tests_failed, g_tests_run, g_tests_skipped);
    return g_tests_failed == 0 ? 0 : 1;
}
#endif
