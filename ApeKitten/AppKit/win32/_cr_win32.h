/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _cr_win32.h: the C interface between the Objective-C files of the Win32 backend and its C++ files (GDI+, GDI). No
 * Windows header and no Objective-C type here: both sides include it. CGContextRef is a struct CGContext *, CGImageRef
 * a struct CGImage * (CoreGraphics.h).
 */
#ifndef APEKITTEN_APPKIT_CRWIN32_H
#define APEKITTEN_APPKIT_CRWIN32_H

#include <stddef.h>
#include <stdint.h>

#include "../backend/_crb_textflags.h"

#ifdef __cplusplus
extern "C" {
#endif

struct CGContext;
struct CGImage;
struct _CRTextLayout;

/* --- Images (CRGraphics.cpp): 32 bit premultiplied ARGB, top down, rows width * 4 bytes apart --- */

struct CGImage *_cr_image_create(size_t width, size_t height);
/* An image over the caller's pixels (NULL: zeroed ones of its own), rows `stride` bytes apart (a multiple of 4), for a
   context to draw into; it has no GDI bitmap. opaque: the alpha byte of the pixels means nothing. */
struct CGImage *_cr_image_create_over(void *data, size_t width, size_t height, size_t stride, int opaque);
/* A new image (as of _cr_image_create) with the pixels as they are now; opaque ones get alpha 255 */
struct CGImage *_cr_image_copy(struct CGImage *image);
struct CGImage *_cr_image_retain(struct CGImage *image);
void _cr_image_release(struct CGImage *image);
size_t _cr_image_width(struct CGImage *image);
size_t _cr_image_height(struct CGImage *image);
/* The pixels, after what was drawn has arrived in them */
unsigned char *_cr_image_pixels(struct CGImage *image, size_t *stride);
struct CGImage *_cr_image_decode(const void *bytes, size_t length);
/* The GDI bitmap (an HBITMAP, a DIB section) which holds the pixels, for BitBlt */
void *_cr_image_hbitmap(struct CGImage *image);

/* --- Contexts (CRGraphics.cpp) --- */

struct CGContext *_cr_gfx_create(struct CGImage *target);
struct CGContext *_cr_gfx_retain(struct CGContext *c);
void _cr_gfx_release(struct CGContext *c);
struct CGImage *_cr_gfx_target(struct CGContext *c);

void _cr_gfx_save(struct CGContext *c);
void _cr_gfx_restore(struct CGContext *c);
/* _crb_begin_group and _crb_end_group */
void _cr_gfx_begin_group(struct CGContext *c);
void _cr_gfx_end_group(struct CGContext *c, double alpha);
void _cr_gfx_translate(struct CGContext *c, double tx, double ty);
void _cr_gfx_scale(struct CGContext *c, double sx, double sy);
/* m is a, b, c, d, tx, ty as in CGAffineTransform */
void _cr_gfx_concat(struct CGContext *c, const double m[6]);
void _cr_gfx_get_ctm(struct CGContext *c, double m[6]);
void _cr_gfx_set_ctm(struct CGContext *c, const double m[6]);
/* Which way y points (_crb_set_flipped); not set: by the sign of the y scale */
void _cr_gfx_set_flipped(struct CGContext *c, int flipped);
int _cr_gfx_is_flipped(struct CGContext *c);
double _cr_gfx_pixel_scale(struct CGContext *c);

void _cr_gfx_clip_rect(struct CGContext *c, double x, double y, double w, double h);
/* The clip's bounds in user space as x, y, width, height; 0 for an empty clip */
int _cr_gfx_clip_bounds(struct CGContext *c, double out[4]);
void _cr_gfx_clip_mask(struct CGContext *c, double x, double y, double w, double h, struct CGImage *mask);
void _cr_gfx_clip_path(struct CGContext *c, int even_odd);

void _cr_gfx_set_color(struct CGContext *c, int stroke, const double rgba[4]);
/* _crb_set_pattern; the state keeps a reference to the picture */
void _cr_gfx_set_pattern(struct CGContext *c, int stroke, struct CGImage *tile, const double place[6]);
void _cr_gfx_set_alpha(struct CGContext *c, double alpha);
void _cr_gfx_set_interpolation(struct CGContext *c, int quality); /* CGInterpolationQuality */
double _cr_gfx_alpha(struct CGContext *c);
/* The text flags of the graphics state (CRContextText* of backend/_crb_textflags.h; 0: as the system) */
void _cr_gfx_set_text_flags(struct CGContext *c, int flags);
int _cr_gfx_text_flags(struct CGContext *c);
/* The pixels of the target are opaque: its alpha byte means nothing, so text may use the colour fringes of ClearType */
int _cr_gfx_target_opaque(struct CGContext *c);
/* A new image like _cr_image_create, but opaque: GDI+ draws ClearType text into it (the back buffer of a window) */
struct CGImage *_cr_image_create_opaque(size_t width, size_t height);
/* GDI+ leaves the alpha byte of an opaque image as it likes: 255 again, for whoever reads the pixels as ARGB */
void _cr_image_fix_alpha(struct CGImage *image);
void _cr_gfx_set_line_width(struct CGContext *c, double width);
void _cr_gfx_set_hairline(struct CGContext *c);
void _cr_gfx_set_line_cap(struct CGContext *c, int cap);   /* CGLineCap */
void _cr_gfx_set_line_join(struct CGContext *c, int join); /* CGLineJoin */
void _cr_gfx_set_miter_limit(struct CGContext *c, double limit);
void _cr_gfx_set_dash(struct CGContext *c, double phase, const double *lengths, size_t count);

void _cr_gfx_begin_path(struct CGContext *c);
void _cr_gfx_move_to(struct CGContext *c, double x, double y);
void _cr_gfx_line_to(struct CGContext *c, double x, double y);
void _cr_gfx_curve_to(struct CGContext *c, double x1, double y1, double x2, double y2, double x, double y);
void _cr_gfx_close_path(struct CGContext *c);
void _cr_gfx_add_rect(struct CGContext *c, double x, double y, double w, double h);
void _cr_gfx_add_arc(struct CGContext *c, double x, double y, double radius, double start, double end, int clockwise);

/* Fill and/or stroke the path with the colours of the state, then drop it */
void _cr_gfx_draw_path(struct CGContext *c, int fill, int even_odd, int stroke);
/* The same with a colour of its own (fill, or stroke) */
void _cr_gfx_paint_path(struct CGContext *c, int stroke, const double rgba[4]);
/* The same with a picture which repeats (_crb_paint_path_pattern): place leads from its pixels to those of the target */
void _cr_gfx_paint_path_pattern(struct CGContext *c, int even_odd, int stroke, struct CGImage *tile,
                                const double place[6], double alpha);

/* The first row of the image is at the end of the rectangle with the greatest y; with `upright` at the top, also where y
   points down (_cr_gfx_is_flipped) */
void _cr_gfx_draw_image(struct CGContext *c, double x, double y, double w, double h, struct CGImage *image,
                        int upright, double alpha);
/* _crb_composite_image; the rectangles are x, y, width, height */
void _cr_gfx_composite_image(struct CGContext *c, const double rect[4], const double whole[4], struct CGImage *image,
                             int upright, int operation, double alpha);
/* count stops of location, red, green, blue, alpha. ends: x, y and the radius (without a meaning when it is not radial) of
   the start, then of the end. extend_before / after: paint beyond the ends */
void _cr_gfx_draw_gradient(struct CGContext *c, const double (*stops)[5], size_t count, int radial,
                           const double ends[6], int extend_before, int extend_after);
/* The alpha of `shape` (drawn pad units in from its top left) blurred, painted in the colour with its top left at
   (-pad, -pad). The image is changed. */
void _cr_gfx_draw_blurred(struct CGContext *c, struct CGImage *shape, int pad, int box_radius, const double rgba[4]);
/* For CRTextGDIPlus.cpp: the Gdiplus::Graphics of the context with the transform of its user space, until the end call.
   NULL without a context, and when nothing would be visible (a scale of 0): then there is no end call. */
void *_cr_gfx_begin_text(struct CGContext *c);
void _cr_gfx_end_text(struct CGContext *c);

/* --- Text (CRTextGDIPlus.cpp) --- */

/* context may be NULL (measuring). alignment: CRTextAlignment. Strings are UTF-8. traits: CRFontTraits (bit 0 bold,
   bit 1 italic; GDI+ has no other weights). */
struct _CRTextLayout *_cr_gp_text_create(struct CGContext *context, const char *text, const char *family,
                                         double size, int traits, int alignment, double max_width);
void _cr_gp_text_size(struct _CRTextLayout *layout, double *width, double *height);
long _cr_gp_text_line_count(struct _CRTextLayout *layout);
/* The height of a line and how far below its top the baseline is, in points */
void _cr_gp_font_metrics(const char *family, double size, int traits, double *line_height, double *ascent);
void _cr_gp_text_draw(struct _CRTextLayout *layout, struct CGContext *c, const double rgba[4]);
void _cr_gp_text_release(struct _CRTextLayout *layout);
/* Single line runs (_crb_text_measure_run and the others of backend/_crb_text.h). The text is UTF-8 of byte_len bytes. */
void _cr_gp_run_metrics(const char *family, double size, int traits, double *ascent, double *descent, double *leading);
double _cr_gp_run_measure(const char *family, double size, int traits, const char *utf8, size_t byte_len);
void _cr_gp_run_draw(struct CGContext *c, double x, double baseline_y, const char *family, double size, int traits,
                     const double rgba[4], const char *utf8, size_t byte_len);
void _cr_gp_font_families(void (*add)(const char *name, void *data), void *data);
int _cr_gp_font_family_exists(const char *family);

/* How text is smoothed: the system's setting (SPI_GETFONTSMOOTHING, SPI_GETFONTSMOOTHINGTYPE and its contrast), read
   again when the system says it changed; or the one a test chose */
enum { CR_TEXT_SMOOTH_OFF = 0, CR_TEXT_SMOOTH_GRAY = 1, CR_TEXT_SMOOTH_LCD = 2 };
int _cr_win32_text_smoothing(void);
/* The system settings changed (WM_SETTINGCHANGE): read them again */
void _cr_win32_text_smoothing_changed(void);
/* mode: a CR_TEXT_SMOOTH_ value instead of the system's setting, or -1 for the system's again. For tests. */
void _cr_win32_text_smoothing_override(int mode);
/* The CR_TEXT_SMOOTH_ mode GDI+ was asked for by the last drawing of text (-1: none yet). For tests: the GDI+ of Wine
   draws every text in grey, whatever it is asked for. */
int _cr_win32_text_last_drawn(void);

/* --- The activation context of the DLL (CRActCtx.m) --- */

typedef struct {
    uintptr_t cookie;
    int active;
} _CRActCtxScope;

_CRActCtxScope _cr_actctx_enter(void);
void _cr_actctx_leave(_CRActCtxScope *scope);

/* From here to the end of the block the system's controls and dialogs are those of common controls 6, whatever the
   manifest of the EXE says. Put it where a control or a dialog of the system is made. */
#define CR_ACTCTX_SCOPE \
    __attribute__((cleanup(_cr_actctx_leave))) _CRActCtxScope _cr_actctx = _cr_actctx_enter()

/* --- The file dialog (CRShellDialogs.cpp) --- */

/* owner: an HWND or NULL; title, name (the suggested one, save only), prompt (the label of the accept button), folder
   (a full path to start in) and filter (files only: the patterns "*.mp3;*.flac" of what can be chosen, which the dialog
   shows as filter_name) may be NULL. add is called with the path of each chosen item which has one.
   save_events (save only, may be NULL): asked before the dialog closes; the dialog then does not ask itself whether a
   file is replaced.
   0: cancelled, or there is no dialog. */
typedef struct {
    /* path: what the dialog would answer with. typed: the text of its name field, or NULL. dialog: its HWND, or NULL.
       0: the dialog stays open. */
    int (*may_end)(const wchar_t *path, const wchar_t *typed, void *dialog, void *data);
    void *data;
} _CRSaveDialogEvents;

int _cr_shell_file_dialog(void *owner, int save, int folders, int multiple, const wchar_t *title, const wchar_t *name,
                          const wchar_t *prompt, const wchar_t *folder, const wchar_t *filter_name,
                          const wchar_t *filter, const _CRSaveDialogEvents *save_events,
                          void (*add)(const wchar_t *path, void *data), void *data);

/* --- The Recycle Bin (CRShellTrash.cpp) --- */

/* Moves a file or folder (a full path with backslashes) to the Recycle Bin, never deleting it for good. Returns an
   HRESULT; on success *new_path is the place it has there (the caller frees it), or NULL when it cannot be told. */
long _cr_shell_trash(const wchar_t *path, wchar_t **new_path);

/* --- The theme of the system (CRThemeSystem.cpp) --- */

typedef struct {
    double window_bg[3], window_fg[3], view_bg[3], view_fg[3], accent_bg[3], accent_fg[3];
    double disabled_fg[3]; /* a text which is disabled, on view_bg */
    int dark;            /* the background is dark: also with a dark high contrast scheme */
    int contrast;          /* the colours are those of a high contrast scheme */
    char font_family[128]; /* UTF-8: the face of the message boxes */
} _CRSystemTheme;

/* appearance: -1 the system's choice, 0 light, 1 dark */
void _cr_system_theme(_CRSystemTheme *theme, int appearance);
/* Whether the user has a high contrast scheme; the tests put their own in its place */
extern int (*_cr_system_high_contrast)(void);
/* A colour of the system (GetSysColor), 0x00BBGGRR; the tests put their own in its place */
extern unsigned long (*_cr_system_color)(int index);

/* --- CRTheme.m --- */

/* To be called when the system settings have changed (WM_SETTINGCHANGE, WM_SYSCOLORCHANGE,
   WM_DWMCOLORIZATIONCOLORCHANGED): reloads the theme and tells the shared code and the program */
void _CRWin32ThemeChanged(void);

/* The system's controls are to be dark: in the dark theme, not with a high contrast scheme, whose colours they know */
int _cr_win32_dark_controls(void);

/* (CRWindow.m) Repaints every window and gives its title bar the light or dark look of the theme */
void _cr_win32_windows_theme_changed(void);

#ifdef __cplusplus
}
#endif

#endif /* APEKITTEN_APPKIT_CRWIN32_H */
