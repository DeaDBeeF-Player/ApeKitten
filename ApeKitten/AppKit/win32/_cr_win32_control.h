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

/* The native controls which are painted here in the dark theme (CRDarkControls.m) */
typedef enum {
    _CRNativeOther,
    _CRNativeButton, /* push buttons, check boxes, radio buttons */
    _CRNativeCombo,
    _CRNativeTabs,
    _CRNativeSlider,
    _CRNativeProgress,
    _CRNativeScroller /* scroll bars, and text views, which have one */
} _CRNativeKind;

@interface _CRWin32Control : _CRWin32View {
@public
    _CRNativeKind nativeKind;
    BOOL dark;   /* it has the look of the dark theme now */
    int darkHot; /* dark: the pointer is over it (over a tab: the number of the tab, from 1) */
    int scrollerLook;        /* _cr_win32_give_scroller_look */
    RECT placeAsked, placed; /* the place which the layout gave it, and what came of it (a combo box has its own height) */
    BOOL enabled;
    BOOL inert; /* the native control is not shown: the peer paints what there is itself, takes no focus */
    BOOL ownerDrawn;
    BOOL pressTaken; /* the window took the last secondary press on it: the release isn't for the native control */
    NSString *fontFamily; /* nil: the system's */
    double fontSize;      /* points */
    BOOL fontBold;
    HFONT font; /* of the native control, made for fontScale */
    double fontScale;
    HBRUSH background; /* what is behind the native control, NULL: not made yet */
    uint64_t backgroundHash;
    RECT backgroundRect;  /* where the control was in its window when that was made */
    BOOL backgroundStale; /* what is behind it has changed while the control was not to be seen */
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
/* The same, before that, for messages which are not for a part of the control (the edit of a combo box) */
- (BOOL)ownMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result;
/* The native control (or `part` of it) has painted its client area into `dc`: what the peer draws over it */
- (void)nativePart:(HWND)part paintedInto:(HDC)dc;
/* The window of the peer's native control, in pixels, for the frame of the peer in pixels */
- (RECT)nativeRectForFrame:(RECT)frame scale:(double)scale;
/* How many points of its frame the ancestors may cut off without the native control being clipped there (0: none) */
- (int)clipTolerance;
/* A key press while the native control has the focus, before the window has its turn. YES: used up. */
- (BOOL)keyBeforeWindow:(WPARAM)key;
/* YES: the keys are for the native control alone (a list which it has open) */
- (BOOL)keyGoesToControl;
/* The program (or Tab) gave the peer the focus, not a click in it */
- (void)focusedByProgram;
/* The font of the peer changed: the native control has it already */
- (void)fontChanged;
/* The colours of the theme changed (`dark` is set already) */
- (void)themeChanged;
/* The whole window of the native control painted with CoreGraphics over what is behind it and put into `dc` at x, y
   (`paint` draws in points of the control; the whole window when painting a non-client area) */
- (void)paintWindowRectInto:(HDC)dc at:(int)destX y:(int)destY width:(int)pw height:(int)ph disabled:(BOOL)disabled
                      paint:(void (^)(CGContextRef c, CGFloat w, CGFloat h))paint;
/* An owner drawn button: its face, in points */
- (void)paintFace:(CGContextRef)context width:(CGFloat)width height:(CGFloat)height state:(UINT)state;
/* The controls which are one Tab stop with this one, itself included, as they are placed (a group of radio buttons, the
   segments of a control); nil: it is a stop of its own */
- (NSArray<_CRWin32Control *> *)groupByPlace;
/* Of a member of such a group: whether it is the one which is on, and what an arrow key does to one which is not */
- (BOOL)isChosen;
- (void)choose;
@end

#define CR_WM_SHOW_LIST (WM_APP + 46) /* to a combo box: its modern list opens */

/* --- CRFocus.m --- */

BOOL _cr_win32_control_is_tab_stop(_CRWin32Control *peer);
/* The member of a group which gets the focus when the group does, nil: none can */
_CRWin32View *_cr_win32_group_focus_target(NSArray<_CRWin32Control *> *group);
/* The peer got the focus by a key: its control shows the mark of the focus from now on */
void _cr_win32_show_focus_mark(_CRWin32View *v);
/* An arrow key in a member of a group: the next (or previous) one gets the focus, and with `chooses` is chosen. YES: the
   key is used up (also at the end of a group which does not wrap). */
BOOL _cr_win32_group_key(_CRWin32Control *peer, BOOL forward, BOOL wraps, BOOL chooses);
/* A press on the native control gives it the focus (or it has it already) */
BOOL _cr_win32_click_takes_focus(_CRWin32Control *peer);
/* WM_LBUTTONDOWN or WM_LBUTTONDBLCLK of a native control, which leaves the focus where it is */
LRESULT _cr_win32_press(_CRWin32Control *peer, UINT message, WPARAM wparam, LPARAM lparam);
/* The messages of a combo box which takes the focus only while its list is open; YES: handled, with *result */
BOOL _cr_win32_popup_borrows_focus(_CRWin32Control *peer, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result);
void _cr_win32_popup_closed(_CRWin32Control *peer); /* CBN_CLOSEUP */
/* The window which got or lost the focus is such a combo box: the other one of the two still counts as focused */
BOOL _cr_win32_focus_is_borrowed(HWND other);

/* --- CRTextField.m --- */

/* The colour of the text of a text field's peer, on an emphasized selected row or elsewhere. NO, rgba untouched: the
   field has none of its own and is on no emphasized row, so the theme's colour of the place is the one. */
BOOL _cr_win32_text_color(_CRWin32Control *peer, BOOL emphasized, CGFloat rgba[4]);

/* The text colour of the field's native EDIT: the field's own colour, never the emphasized one of a selected row (the
   EDIT is on the entry background). NO, rgba untouched: the theme's text colour. */
BOOL _cr_win32_edit_text_color(_CRWin32Control *peer, CGFloat rgba[4]);

/* WM_CONTEXTMENU of the native text of a peer: its modern menu. NO: those are not in use, it shows its own. */
BOOL _cr_win32_show_text_menu(_CRWin32Control *peer, HWND edit, LPARAM lparam);

/* --- CRTextView.m --- */

/* The find dialog, if it is open, takes the colours of the theme there is now */
void _cr_win32_find_theme_changed(void);

/* The Edit menu's actions on the peer of a text view; NO from the first: not one */
BOOL _cr_win32_is_text_view(_CRWin32View *peer);
BOOL _cr_win32_text_view_validate(_CRWin32View *peer, SEL action);
void _cr_win32_text_view_perform(_CRWin32View *peer, SEL action);

/* --- CRDarkControls.m --- */

/* The native control gets the look of the theme there is now: when it comes into a window, and when the theme changes */
void _cr_win32_native_update_look(_CRWin32Control *peer);
/* A message of the native control. YES: handled, with *result. */
BOOL _cr_win32_dark_message(_CRWin32Control *peer, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result);
/* The native control, or the part of it with this window, has handled the message */
void _cr_win32_dark_after(_CRWin32Control *peer, HWND part, UINT message);
/* Paints the non-client area of a text field with a bezel */
void _cr_win32_dark_field_frame(_CRWin32Control *peer, BOOL focused);
/* A dialog of the system made of buttons, fields and labels, for its hook procedure: at WM_INITDIALOG... */
void _cr_win32_dark_dialog_begin(HWND dialog);
/* ...for the WM_CTLCOLOR messages (NULL: the dialog is not dark, or it is another message)... */
HBRUSH _cr_win32_dark_dialog_colours(UINT message, HDC dc);
/* ...and when the theme has changed */
void _cr_win32_dark_dialog_update(HWND dialog);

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
/* A font for a native control (family nil: the system's; size in points), the caller's to delete */
HFONT _cr_win32_font_create(NSString *family, double size, BOOL bold, BOOL italic, double scale);
/* The native control has to be painted again */
void _cr_win32_native_redraw(_CRWin32Control *peer);
/* The layout of the window, and its picture, are to be made again */
void _cr_win32_control_changed(_CRWin32View *peer);
NSString *_cr_win32_window_text(HWND hwnd);

#endif /* _WIN32 */

#endif /* APEKITTEN_APPKIT_CRWIN32CONTROL_H */
