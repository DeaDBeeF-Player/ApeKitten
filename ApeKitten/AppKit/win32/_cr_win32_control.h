/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _cr_win32_control.h: what the files of the controls share (CRNative.m, CRControl.m, CRTextField.m). The peer of a
 * control is a _CRWin32Control. One with a native control owns a child window (hwnd): that window is a child of the
 * window the peer is in, or of a hidden window while it is in none, so it keeps its state. The others paint themselves.
 */
#ifndef APEKITTEN_APPKIT_CRWIN32CONTROL_H
#define APEKITTEN_APPKIT_CRWIN32CONTROL_H

#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../_CRControls.h"
#include <commctrl.h>

@interface _CRWin32Control : _CRWin32View {
@public
    BOOL enabled;
    BOOL inert; /* the native control is not shown: the peer paints what there is itself, takes no focus */
    BOOL ownerDrawn;
    NSString *fontFamily; /* nil: the system's */
    double fontSize;      /* points */
    BOOL fontBold;
    HFONT font; /* of the native control, made for fontScale */
    double fontScale;
    HBRUSH background; /* what is behind the native control, NULL: not made yet */
    uint64_t backgroundHash;
}
/* --- What the messages of the native control call --- */
- (void)command:(unsigned)code;                 /* WM_COMMAND */
- (void)scrolled:(unsigned)code;                /* WM_HSCROLL, WM_VSCROLL */
- (void)drawOwned:(const DRAWITEMSTRUCT *)item; /* WM_DRAWITEM */
- (void)notified:(const NMHDR *)header;         /* WM_NOTIFY */
- (void)focusChanged:(BOOL)focused;
/* A key press while the native control has the focus, after the window had its turn. YES: used up. */
- (BOOL)nativeKey:(WPARAM)key;
/* A message of the native control, before it gets it. YES: handled, with *result. */
- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result;
/* The window of the peer's native control, in pixels, for the frame of the peer in pixels */
- (RECT)nativeRectForFrame:(RECT)frame scale:(double)scale;
/* A key press while the native control has the focus, before the window has its turn. YES: used up. */
- (BOOL)keyBeforeWindow:(WPARAM)key;
/* YES: the keys are for the native control alone (a list which it has open) */
- (BOOL)keyGoesToControl;
/* The program (or Tab) gave the peer the focus, not a click in it */
- (void)focusedByProgram;
/* The font of the peer changed: the native control has it already */
- (void)fontChanged;
/* An owner drawn button: its face, in points */
- (void)paintFace:(CGContextRef)context width:(CGFloat)width height:(CGFloat)height state:(UINT)state;
@end

/* --- CRTextField.m --- */

/* The colour of the text of a text field's peer, on an emphasized selected row or elsewhere. NO, rgba untouched: the
   field has none of its own and is on no emphasized row, so the theme's colour of the place is the one. */
BOOL _cr_win32_text_color(_CRWin32Control *peer, BOOL emphasized, CGFloat rgba[4]);

/* --- CRTextField.m: fields as cells of a table --- */

/* A primary click without modifiers on the peer hit in a row (nil: none). YES: it starts the editing of a cell, so it
   does not activate the row. wasSelected: the row was the only selected one before the click. */
BOOL _cr_win32_cell_click(_CRWin32Window *w, _CRWin32View *hit, int clicks, BOOL wasSelected);
/* Return on a row: edits its first editable cell; NO: it has none */
BOOL _cr_win32_cell_edit_row(_CRWin32View *row);

/* --- CRTable.m --- */

/* The row of a table which the peer is in (or is), and that table; nil if it is in none */
_CRWin32View *_cr_win32_table_row_of(_CRWin32View *v, _CRWin32View **table);
_CRWin32View *_cr_win32_table_row(_CRWin32View *table, NSInteger index);
NSInteger _cr_win32_table_row_index(_CRWin32View *row);
/* The row is selected, and it alone */
BOOL _cr_win32_table_only_selected(_CRWin32View *row);
void _cr_win32_table_scroll_to(_CRWin32View *row);

/* --- CRTextView.m --- */

/* The Edit menu's actions on the peer of a text view; NO from the first: not one */
BOOL _cr_win32_is_text_view(_CRWin32View *peer);
BOOL _cr_win32_text_view_validate(_CRWin32View *peer, SEL action);
void _cr_win32_text_view_perform(_CRWin32View *peer, SEL action);

/* --- CRNative.m --- */

/* Makes the native control of a peer */
void _cr_win32_native_create(_CRWin32Control *peer, const WCHAR *windowClass, DWORD style, DWORD exStyle);
/* A window which is a part of the native control (the edit of a combo box): its keys, focus and messages are the
   peer's too. The peer takes the property away again before it destroys the control. */
void _cr_win32_native_attach(_CRWin32Control *peer, HWND part);
void _cr_win32_native_detach(HWND part);
/* The scale of the window the peer is in, else that of the system */
double _cr_win32_peer_scale(_CRWin32View *peer);
/* Gives the native control its font for a scale (nothing to do if it has it) */
void _cr_win32_native_apply_font(_CRWin32Control *peer, double scale);
/* The size of a text in the font of the native control, in points */
NSSize _cr_win32_native_text_size(_CRWin32Control *peer, NSString *text);
/* The height of a line and the baseline in it, in points, of the peer's font */
void _cr_win32_font_metrics(_CRWin32Control *peer, double *lineHeight, double *ascent);
NSString *_cr_win32_font_family(_CRWin32Control *peer);
/* The native control has to be painted again */
void _cr_win32_native_redraw(_CRWin32Control *peer);
/* The layout of the window, and its picture, are to be made again */
void _cr_win32_control_changed(_CRWin32View *peer);
NSString *_cr_win32_window_text(HWND hwnd);

#endif /* _WIN32 */

#endif /* APEKITTEN_APPKIT_CRWIN32CONTROL_H */
