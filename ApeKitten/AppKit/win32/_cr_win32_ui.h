/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _cr_win32_ui.h: what the Objective-C files of the Win32 backend share about windows and views.
 *
 * A window is one HWND. The peer of a view (CRViewPeer) is a _CRWin32View: a record of parent, frame and visibility in
 * the tree of its window, which paints the whole tree into a back buffer. A peer of a control is a subclass of it, which
 * overrides the hooks below and may own a child window (hwnd); the tree places and shows that one.
 *
 * Frames are in points, relative to the parent, y pointing down. The root peer of a window covers the client area.
 */
#ifndef APEKITTEN_APPKIT_CRWIN32UI_H
#define APEKITTEN_APPKIT_CRWIN32UI_H

#ifdef _WIN32

/* Windows 10, for per monitor DPI. Before anything else: Foundation's headers bring Windows headers along. */
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#import "../_CRWindow.h"

/* In Objective-C windows.h leaves BOOL alone: what the system writes or returns as its own BOOL (4 bytes) is WINBOOL */
#include <windows.h>

#import "_cr_win32.h"

@class _CRWin32Window;

/* What a peer was measured to be (_crb_view_measure), and for what it was asked */
typedef struct {
    BOOL vertical;
    int forSize;
    int shownWidth, shownHeight; /* of the content of a scroll view: what shows of it */
    int minimum, natural;
} _CRWin32Measured;

#define CR_MEASURED_COUNT 6

/* Places in the picture of a window, in pixels (CRPaint.m) */
#define CR_PLACES_COUNT 12
typedef struct {
    int count;
    RECT rects[CR_PLACES_COUNT];
} _CRWin32Places;

/* Where a peer is in the back buffer of its window (CRPaint.m), in points of the window */
typedef struct {
    unsigned window; /* the serial number of that window, 0: it is in none */
    int x, y, width, height;
    NSRect outer; /* with the shadow of its layer, if that shows outside */
    NSRect shown; /* what the peers around it let show of that */
    double opacity;
    BOOL clips;
    BOOL below; /* what is in it knows its place too; NO: none of it shows */
} _CRWin32Painted;

/* What a layout does to native controls */
typedef enum {
    CRNativeStays,
    CRNativeMoves,       /* also: is cut off somewhere else */
    CRNativeComesOrGoes
} CRNativeChange;

@interface _CRWin32View : NSObject {
@public
    _CRWin32Painted painted;
    BOOL needsPaint; /* it looks different: found out by the layout which goes on */
    _CRWin32Measured measured[CR_MEASURED_COUNT]; /* a ring: the oldest one makes room */
    unsigned measuredCount;                       /* how many were put into it */
    unsigned measuredGeneration;                  /* they count for this one (_cr_win32_sizes_changed) */
    unsigned laidOutGeneration;                   /* it was laid out for this one, */
    int laidOutWidth, laidOutHeight;              /* and in this size */
    /* _crb_view_set_layout_inside: a layout of the window leaves it out when nothing in it has asked for one */
    BOOL layoutInside;
    BOOL layoutAsked;        /* it, or something in it, has asked for a layout since its last one */
    unsigned laidOutTheme;   /* its last one was with this theme, 0: there was none */
    double laidOutScale;     /* and with this scale of the window */
    void *view; /* the NSView, unretained; NULL for the root of a window and for a view which has gone */
    __unsafe_unretained _CRWin32View *parent;
    NSMutableArray<_CRWin32View *> *children; /* in the order they are painted: the last one is on top */
    __unsafe_unretained _CRWin32Window *window; /* set for the root only */
    int x, y, width, height;
    int requestWidth, requestHeight; /* _crb_view_set_size_request, -1: none */
    double opacity; /* _crb_view_set_opacity, 1 at first */
    BOOL visible;
    BOOL paneHidden;  /* a pane of a split view which is not shown */
    BOOL clips;       /* _crb_view_set_clips */
    BOOL clipsNative; /* whether the native controls in it were cut off at its edges when they were placed */
    BOOL hostsSubviews;
    BOOL hasDraw;
    BOOL customLayout;
    BOOL expands;
    BOOL scrolledContent; /* directly in the scrolled area of a scroll view */
    BOOL editsText;       /* it has the keys while it has the focus */
    NSString *cursorName; /* _crb_view_set_cursor */
    NSString *toolTip;    /* _crb_view_set_tooltip, nil: none */
    HWND hwnd;            /* the native control, NULL for a view without a window */
    HWND tipControl;      /* the tool tip of the native control, NULL: none (a view without a window has the window's) */
    BOOL tipDark;         /* it has the dark look */
}
/* --- Hooks for peers of controls --- */

/* The minimum and natural size along one axis, without the size request */
- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural;
/* The first baseline at the natural height, -1: none */
- (int)baselineForNaturalHeight:(int)natural;
/* The peer's own content, under its children; the context has its origin at the top left of the peer */
- (void)paintInContext:(CGContextRef)context;
- (BOOL)isTabStop;
/* The peer which has the focus when the program gives it to this one (a part of it) */
- (_CRWin32View *)focusTarget;
/* Escape (or Return) is the peer's own, not that of a button of the window */
- (BOOL)keepsKeyEscape:(BOOL)escape;
/* The height asked for depends on the width given */
- (BOOL)heightDependsOnWidth;
/* The peer places the children which are parts of itself (the segments of a segmented control) */
- (void)layoutNativeChildren;
/* The native control goes where the peer is, at (x, y) points of its window, and shows the part its ancestors leave
   visible (CRNative.m) */
- (void)syncNativeAtScale:(double)scale x:(int)x y:(int)y shown:(BOOL)shown;
/* What that would change on the screen now */
- (CRNativeChange)nativeChangeAtScale:(double)scale x:(int)x y:(int)y shown:(BOOL)shown;
/* The native control leaves its window, which may be destroyed */
- (void)parkNative;
/* A button went down on the peer or on what is in it, at (x, y) of the peer; before the view hears of it */
- (void)pointerPressed:(unsigned)button clicks:(int)clicks modifiers:(NSEventModifierFlags)flags x:(double)x
                     y:(double)y;
/* The pointer has moved with the left button held since a press on the peer or in it, by (dx, dy) from where that was */
- (void)pointerDraggedByX:(double)dx y:(double)dy;
/* The left button was let go after a press on the peer or in it (not told when a drag took the press) */
- (void)pointerReleased;
/* What is painted over the peer's children */
- (void)paintOverChildrenInContext:(CGContextRef)context;
/* A key which the window and the view of the focused peer had no use for. YES: used up. */
- (BOOL)keyUnused:(CRKey)key modifiers:(NSEventModifierFlags)flags;
/* A wheel which no view took, in notches (positive: right, down). YES: the peer scrolled. */
- (BOOL)wheelByX:(double)dx y:(double)dy;
/* The scroll view which holds the peer as its content has moved it */
- (void)contentScrolled;
/* Asked by a scroll view of its content. YES: the peer scrolls itself, with a vertical scroller if one is allowed, and
   gets the size of the viewport. */
- (BOOL)scrollsItselfWithScroller:(BOOL)allowed;
/* The peer is in a selected row of the table which has the focus: its text takes the selection's text colour */
- (BOOL)onEmphasizedSelection;
/* The peer is in a section title of a source list */
- (BOOL)onSourceListHeading;
@end

/* What a scroll view shows of its content, which is the only peer in it */
@interface _CRWin32Viewport : _CRWin32View {
@public
    BOOL flat;       /* all that is painted behind the content has one colour, so the pixels can move with it (CRPaint.m) */
    uint32_t behind; /* that colour */
}
@end

@interface _CRWin32Window : NSObject {
@public
    HWND hwnd;
    void *nsWindow; /* the NSWindow, unretained; NULL once it is going away */
    _CRWin32View *root;
    _CRWin32View *content;
    _CRWin32View *toolbar; /* above the content, nil: none */
    _CRWin32View *menuView; /* a menu bar which is a view, above the toolbar; nil: none */
    id menuBar;            /* what the native menu bar was built from (CRMenu.m), nil: none */
    BOOL menuHidden;       /* either one takes no room */
    BOOL entersMenu;       /* the keyboard goes into the native menu bar, or is in it, which is shown for a moment */
    /* a popup window (CRPopup.m) */
    id popup;           /* what that file knows of it, nil: another window */
    BOOL layered;       /* it is shown by UpdateLayeredWindow: with an alpha for each pixel, and without WM_PAINT */
    BOOL renderPosted;  /* it is painted again soon */
    double fixedScale;  /* that of its monitor, which the system tells of the window only when it is there; 0: ask it */
    _CRWin32View *focus; /* the peer with the keyboard focus, nil: none */
    BOOL focusMoved;     /* the keyboard has moved the focus in it: views which paint themselves show the focus from then on */
    CGImageRef back;     /* what was painted last, in pixels */
    /* what of it is not right any more (CRPaint.m) */
    unsigned serial;             /* the number of the window, never 0, by which its peers know that they are in `back` */
    BOOL allDirty;               /* all of it */
    double backScale;            /* the scale it was painted with, 0: not yet */
    int backLine;                /* where the line below the toolbar was painted, -1: there is none */
    _CRWin32Places dirty;        /* to be painted again */
    _CRWin32Places late;         /* the same, but it can wait until something else is painted */
    _CRWin32Places paintedPlaces; /* what is being painted now */
    RECT paintedPlace;            /* the one of them which is */
    CGContextRef paintContext;    /* the context with which that is done, NULL: nothing is painted now */
    _CRWin32Places behindControls; /* what has changed since the native controls were given what is behind them */
    uint64_t paintedPixels; /* how many pixels have been painted into it so far: the tests and the benchmark ask */
    BOOL active, destroying;
    BOOL titleDark;      /* the look its title bar was given */
    BOOL outlivesOwner; /* its owner is that of _crb_window_set_owner */
    HICON iconBig, iconSmall;        /* the window's own icons (WM_SETICON), NULL: the system's */
    BOOL modalBlocked, sheetBlocked; /* why it is disabled */
    BOOL layoutPosted, inLayout, layoutAgain;
    BOOL layoutWhole; /* the posted layout is one of the whole window, else only of these peers: */
    NSMutableArray<_CRWin32View *> *layoutParts; /* nil: none */
    __unsafe_unretained _CRWin32View *slidingPane; /* only compared: the next layout is for it (_crb_split_view_slide_pane) */
    BOOL painting, backReady; /* the back buffer: is being painted; shows the layout which goes to the screen now */
    BOOL animated;     /* it gets another frame for each picture (_crb_window_set_animated) */
    BOOL movesToPlace; /* ... and this place together with its next size */
    POINT place;
    BOOL ahead;        /* the views are laid out and painted for the size which the window gets next: */
    SIZE aheadSize;    /* its client area, in pixels */
    BOOL fitsLater;    /* the next layout gives the window this size (points), or the least one of its content */
    int fitWidth, fitHeight;
    /* the native controls while the screen goes from one picture to the next (_cr_window_show_layout) */
    BOOL quiet;                 /* they come, go and move without a trace on the screen; what that would have changed: */
    _CRWin32Places uncovered;   /* where they were */
    NSMutableArray<_CRWin32View *> *arrived; /* which ones show, or show somewhere else, since */
    NSMutableArray<_CRWin32View *> *leaving; /* those which were taken out, and stay until the picture without them is there */
    int minWidth, minHeight;
    int maxWidth, maxHeight; /* 0: none */
    /* input */
    NSView *pressView; /* the view which got the mouse down which has not been released yet */
    unsigned pressButton;
    BOOL pressActive;
    BOOL trackingLeave;
    NSPoint dragPoint;
    NSPoint pressPoint; /* where the button went down */
    unsigned clickButton;
    int clickCount;
    DWORD clickTime;
    POINT clickPoint;
    HCURSOR cursor;                  /* NULL: hidden */
    NSString *cursorName;            /* the CSS name of it, nil: the default one */
    /* the tool tip of the views without a window of their own: one tool whose rectangle is that of the peer under the
       pointer which has a tool tip (or one around it), with its text */
    HWND tipControl;  /* NULL: not made yet */
    BOOL tipDark;     /* it has the dark look */
    NSString *tipText; /* nil: none shows */
    RECT tipRect;      /* in pixels of the client area */
    /* full screen */
    BOOL fullScreen;
    LONG_PTR savedStyle;
    WINDOWPLACEMENT savedPlacement;
}
@end

/* --- CRView.m --- */

static inline _CRWin32View *_cr_win32_view(CRViewPeer peer) {
    return (__bridge _CRWin32View *)peer;
}

/* A new peer which the caller holds a reference of (_crb_view_release gives it back); it hosts nothing */
CRViewPeer _cr_win32_view_new(void);
_CRWin32Window *_cr_win32_view_window(_CRWin32View *v);
/* The origin of the peer in its topmost ancestor, which is returned */
_CRWin32View *_cr_win32_view_origin(_CRWin32View *v, int *x, int *y);
/* The NSView of the peer or of the nearest one around it, or nil */
NSView *_cr_win32_view_nsview(_CRWin32View *v);
/* The deepest visible peer at a point in the coordinates of the parent of v, or nil */
_CRWin32View *_cr_win32_view_at(_CRWin32View *v, double px, double py);
/* Whether what is in the peer is cut off at its edges. In AppKit only a view with clipsToBounds does that (measured on
   macOS); the parts of a control and what a scroll view shows are always cut off. */
BOOL _cr_win32_view_clips_children(_CRWin32View *v);
/* visible: the part which can show, in the coordinates of the parent of v; what is outside is not painted */
void _cr_win32_view_paint(_CRWin32View *v, CGContextRef context, NSRect visible);
/* Has the views place their subviews, from v down */
void _cr_win32_view_layout(_CRWin32View *v);
/* Nothing in v has asked for a layout since the last one, and v has the same size */
BOOL _cr_win32_view_is_laid_out(_CRWin32View *v);
/* Whether the native controls in v can show: v is visible and not faded to nothing, and so is all that it is in */
BOOL _cr_win32_view_shows(_CRWin32View *v);
/* Puts the child windows where their peers are */
void _cr_win32_view_sync_native(_CRWin32View *v, double scale, int originX, int originY, BOOL visible);
/* The largest change which that would make */
CRNativeChange _cr_win32_view_native_change(_CRWin32View *v, double scale, int originX, int originY, BOOL visible);
void _cr_win32_view_collect_tab_stops(_CRWin32View *v, NSMutableArray<_CRWin32View *> *out);
void _cr_win32_schedule_layout(_CRWin32View *v);
/* What a peer asks for may be another size from now on: all are measured again (every request for a layout of a view says
   so) */
void _cr_win32_sizes_changed(void);
/* The theme changed: no peer counts as laid out any more */
void _cr_win32_layouts_changed(void);
/* While it is on, a peer which was measured since the last _cr_win32_sizes_changed is not measured again. For the layout
   of a window; a program which asks for a size gets it measured. Returns what it was. */
BOOL _cr_win32_keep_sizes(BOOL keep);
/* Takes the native controls of v and of what is in it out of their window */
void _cr_win32_view_park_native(_CRWin32View *v);
/* The same for a part of a window which is shown: those which can be seen go with the next layout, together with the views
   around them, which are still on the screen until then */
void _cr_win32_view_leave_native(_CRWin32View *v);
/* Puts the native windows of the subtree, which are children of window, in the order of the tree; start with
   *below = NULL */
void _cr_win32_view_stack_native(_CRWin32View *v, HWND window, HWND *below);

/* --- CRPaint.m --- */

#define CR_WM_RENDER (WM_APP + 17) /* to a layered popup: it is painted again */

/* All of the window is painted again soon (InvalidateRect, but for a layered popup too): what its peers know does not
   tell what is different, as with another theme */
void _cr_win32_window_invalidate(_CRWin32Window *w);
/* A place of the back buffer (pixels) is not right any more, and is painted again soon */
void _cr_win32_window_add_dirty(_CRWin32Window *w, RECT r);
/* The peers have other places than those they were painted at: adds the old and the new places. A layout ends with it, and
   a paint begins with it. */
void _cr_win32_window_follow(_CRWin32Window *w);
/* The peer looks different: it is painted again soon, with what is in it */
void _cr_win32_view_repaint(_CRWin32View *v);
/* The same for a part of it, in its own points */
void _cr_win32_view_repaint_part(_CRWin32View *v, NSRect part);
/* The peer (or what is in it) got another place, outside of a layout */
void _cr_win32_view_moved(_CRWin32View *v);
/* The peer is about to be taken out of the tree */
void _cr_win32_view_leaves(_CRWin32View *v);
/* The content of a scroll view got another place in what shows of it: moves the pixels where it can */
void _cr_win32_viewport_scrolled(_CRWin32Viewport *viewport, _CRWin32View *content);
void _cr_win32_places_add(_CRWin32Places *places, RECT r);
BOOL _cr_win32_places_touch(const _CRWin32Places *places, const RECT *r);

/* --- CRNative.m --- */

/* What the native controls send to their parent (WM_COMMAND, WM_DRAWITEM, the colours...); NO: not from one. Also
   WM_ERASEBKGND and WM_PRINTCLIENT: YES while a control is painted for a picture. */
BOOL _cr_win32_control_message(_CRWin32Window *w, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result);
/* The window was painted: the native controls over what has changed are painted again */
void _cr_win32_native_refresh(_CRWin32Window *w);
/* Puts the native controls which have arrived into a picture of the client area as they are; behind them is the back
   buffer. Takes the places of the others which show out of the region. */
void _cr_win32_native_print(_CRWin32Window *w, HDC picture, HRGN region);
/* Takes the native controls which wait for it (_cr_win32_view_leave_native) out of the window, quietly if it is so now */
void _cr_win32_native_park_leaving(_CRWin32Window *w);
/* Paints the native controls of the peer and of what is in it into the context, whose origin is at the top left of the
   peer, y pointing down, without what is behind them */
void _cr_win32_native_paint_picture(_CRWin32View *v, CGContextRef context);
/* The theme changed: the native controls of the peer and of what is in it get its look */
void _cr_win32_native_theme_changed(_CRWin32View *v);

/* --- CRDarkControls.m --- */

/* SetWindowTheme with the name of a look, NULL for the usual one; the tests put their own in its place */
extern long (*_cr_win32_set_window_theme)(HWND hwnd, const WCHAR *name);
/* Gives a window which the system paints (a tool tip) the dark look or takes it back, as the theme is now; `given` is
   whether it has it */
void _cr_win32_give_dark_look(HWND hwnd, BOOL *given);
/* Gives a scroll bar, or a window which has one, the look of the Explorer's as the theme is now; `given` is which it has,
   0 at first */
void _cr_win32_give_scroller_look(HWND hwnd, int *given);

/* The program (or Tab) gave the peer the focus: a text field selects its text then */
void _cr_win32_focused_by_program(_CRWin32View *v);

/* --- CRWindow.m --- */

/* The HWND of a window, NULL without one */
HWND _cr_win32_window_hwnd(NSWindow *window);
_CRWin32Window *_cr_win32_window_peer(NSWindow *window);
double _cr_win32_window_scale(_CRWin32Window *w);
void _cr_win32_window_schedule_layout(_CRWin32Window *w);
/* A layout of what is in v only: neither the size nor the place of v changes by it */
void _cr_win32_window_schedule_part(_CRWin32Window *w, _CRWin32View *v);
/* The window is on the screen with a picture, so a change of its native controls waits for the next one */
BOOL _cr_win32_window_keeps_picture(_CRWin32Window *w);
/* An icon of the pixels of the image, scaled to cx x cy (to be destroyed); NULL if that fails */
HICON _cr_win32_icon_of_image(CGImageRef image, int cx, int cy);
/* The first icon of the program's file, in the size cx x cy (to be destroyed); NULL if it has none */
HICON _cr_win32_icon_of_program(int cx, int cy);
/* Lays the views out now, if that was asked for */
void _cr_win32_window_layout_if_needed(_CRWin32Window *w);
/* Lays out and paints the whole window into its back buffer, which is returned (not retained); NULL without a size */
CGImageRef _cr_win32_window_render(NSWindow *window);
/* The same, but only what has changed is painted, as WM_PAINT does it. For tests: the two pictures have to be equal. */
CGImageRef _cr_win32_window_render_changes(NSWindow *window);
/* The keyboard focus of the window: the first responder follows, unless it is the one which moves the focus */
void _cr_win32_window_set_focus(_CRWin32Window *w, _CRWin32View *v);
void _cr_win32_window_set_cursor(_CRWin32Window *w, NSString *name);
/* The peer of a popup window (_crb_popup_window_create), not shown; popup is for the ivar of that name. NULL: no window.
   Without a popup it is one which can be the active window; a layered one is not to be seen until it is given a picture. */
CRWindowPeer _cr_win32_popup_peer_create(void *window, NSSize size, BOOL layered, id popup);
/* The scale of a popup from now on */
void _cr_win32_popup_set_scale(_CRWin32Window *w, double scale);
/* Lays out and paints the back buffer of a popup now, a layered one with its native controls; NO without a size */
BOOL _cr_win32_popup_paint(_CRWin32Window *w);

/* --- CRPopup.m --- */

/* While a popup session is open it gets the mouse and the keys of all windows first, and ends with some messages of its
   owner. YES: the message is handled. Asked by the procedures of the windows and of the native controls. */
BOOL _cr_win32_popup_message(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result);
/* A session is open: its owner keeps the capture */
BOOL _cr_win32_popup_session_is_open(void);
/* The popup is to be shown as it is now */
void _cr_win32_popup_render(_CRWin32Window *w);
/* WM_NCHITTEST of a popup: whether the point (lparam) is one where it has the mouse */
BOOL _cr_win32_popup_has_mouse_at(_CRWin32Window *w, LPARAM lparam);
/* The EDIT of a text field has painted itself: the caret and the selection come over it if the field has the keys in a
   popup. dc: its client area. */
void _cr_win32_popup_field_painted(_CRWin32View *v, HWND edit, HDC dc);
/* What an input method has composed so far in a window, or (result) what it has made of it; cursor: the place in it. nil:
   nothing. The tests put their own in its place, as Wine has no input method. */
extern NSString *(*_cr_win32_composition_text)(HWND hwnd, BOOL result, int *cursor);
/* The HWND of a window, or of a popup, is about to go */
void _cr_win32_popup_window_goes(_CRWin32Window *w);

/* --- CRInput.m --- */

/* The key of a virtual key without a name, from the character TranslateMessage made of it (0: none); AltGr is taken out
   of the flags when it typed that. CRKeyNone: it types nothing. */
CRKey _cr_win32_typed_key(WPARAM wparam, LPARAM lparam, uint32_t character, NSEventModifierFlags *flags);
/* A key goes up while a native control has the focus: a modifier key is told to a window whose menu bar is a view */
void _cr_win32_control_key_up(_CRWin32Window *w, WPARAM wparam, LPARAM lparam);

/* A key press while a native control of the window has the focus; editing: it is one which text is typed into, which
   keeps what it types. YES: the key is used up. */
BOOL _cr_win32_control_key(_CRWin32Window *w, WPARAM wparam, LPARAM lparam, BOOL editing);

/* A point of the client area (pixels) in the coordinates of the window (the content view's origin, y up), and the view
   which a press there would reach */
NSPoint _cr_win32_input_window_point(_CRWin32Window *w, int px, int py);
NSView *_cr_win32_input_view_at(_CRWin32Window *w, int px, int py, _CRWin32View *__strong *peer);
/* A press on a native control, which is to get it: the window sees every press first (-sendEvent:). YES: it took it. */
BOOL _cr_win32_input_window_takes_press(_CRWin32Window *w, unsigned button, int px, int py);
/* The pointer moved over a native control of the window, or left it (hwnd: the control's window; lparam: of the message).
   The control has the messages, but the tracking areas of the views around it go on there. */
void _cr_win32_input_native_motion(_CRWin32Window *w, HWND hwnd, WPARAM wparam, LPARAM lparam);
void _cr_win32_input_native_leave(_CRWin32Window *w);
/* A native control with a peer has this window */
BOOL _cr_win32_native_is_peer(HWND hwnd);
/* NULL: the system's answer. The tests set one, as they cannot move the pointer: the window whose client area it is
   over, NULL for none. */
typedef HWND (*_CRWin32WindowUnderPointer)(void);
extern _CRWin32WindowUnderPointer _cr_win32_window_under_pointer;
/* A drag session takes the press which is going on: its view gets no release, as in AppKit */
void _cr_win32_input_take_press(_CRWin32Window *w);
/* The tool tip of a native control (a peer with an hwnd) follows the peer's toolTip */
void _cr_win32_native_tip_changed(_CRWin32View *v);

/* A press at a point of the client area (pixels), whose message is being handled: 1, or more if it follows the last one so
   soon and so near that it belongs to a double click. (The class of the windows gets no double clicks from the system.) */
int _cr_win32_click_count(_CRWin32Window *w, unsigned button, int px, int py);
/* Mouse and key messages of a window; NO: the message is left to DefWindowProc */
BOOL _cr_win32_input(_CRWin32Window *w, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result);

/* --- CRMenu.m --- */

/* The native menu bar of a menu: an object for _CRWin32Window.menuBar, and its HMENU (NULL if it shows nothing) */
id _cr_win32_menu_bar_create(NSMenu *menu);
HMENU _cr_win32_menu_handle(id bar);
/* WM_INITMENUPOPUP: the popup is filled again from its menu, so that it shows what the items are now */
void _cr_win32_menu_will_open(_CRWin32Window *w, HMENU popup);
/* WM_UNINITMENUPOPUP: the delegate of its menu hears that it closed (menuDidClose:) */
void _cr_win32_menu_did_close(HMENU popup);
/* The window goes away, and will not be told that the menus of its bar which are open close */
void _cr_win32_menu_window_destroyed(_CRWin32Window *w);
/* WM_COMMAND of a menu item of the menu bar; NO: not one */
BOOL _cr_win32_menu_command(_CRWin32Window *w, unsigned command);

/* A context menu which belongs to no view, at a point of the screen; owner gets the messages of the menu */
void _cr_win32_menu_popup_at(NSMenu *menu, HWND owner, POINT point);

/* --- CRStatus.m --- */

/* Shell_NotifyIconW (data: a NOTIFYICONDATAW); the tests put their own in its place, so that none of them puts an icon
   into the taskbar of the computer it runs on */
extern WINBOOL (*_cr_win32_notify_icon)(DWORD message, void *data);
/* The same for Shell_NotifyIconGetRect (icon: a NOTIFYICONIDENTIFIER) */
extern HRESULT (*_cr_win32_notify_icon_rect)(const void *icon, RECT *rect);
/* The class of the window (never shown) which gets the messages of the icons, and the message of a click */
#define CR_STATUS_WINDOW_CLASS L"ApeKittenStatus"
#define CR_WM_STATUS (WM_APP + 40)

/* --- CRPopover.m --- */

/* The window of a popover */
BOOL _cr_win32_is_popover_window(NSWindow *window);

/* --- CRPanels.m --- */

/* Closes the file or color dialog which is open: the program is ending */
void _cr_win32_panel_abort(void);
/* The save dialog while it waits for the answer to a question of ours, which belongs over it; else NULL */
HWND _cr_win32_panel_window(void);

/* --- CREvents.m --- */

NSEventModifierFlags _cr_win32_modifiers(void);
/* The key of a virtual key code which has a name, or of the keypad; CRKeyNone for one which types a character */
CRKey _cr_win32_named_key(WPARAM virtualKey, LPARAM lparam);
/* The character the key types with Shift and the layout, without Control and Alt; 0: none */
uint32_t _cr_win32_key_char(WPARAM virtualKey, LPARAM lparam);
/* The key by which a shortcut is found: the Latin one of the virtual key when Control or Super is held and the layout
   types another script; else the key given */
CRKey _cr_win32_shortcut_key(CRKey key, WPARAM virtualKey, NSEventModifierFlags flags);
/* NULL: the system's translation. The tests set one, so that they do not depend on the keyboard layout of the computer:
   it has the arguments of ToUnicode and is asked for the keys whose characters depend on the layout. */
typedef int (*_CRWin32LayoutTranslate)(UINT virtualKey, UINT scanCode, const BYTE *state, WCHAR *text, int size);
extern _CRWin32LayoutTranslate _cr_win32_layout_translate;
/* TranslateMessage, by way of the above */
void _cr_win32_translate_message(const MSG *message);

/* --- CRApp.m --- */

/* Handles messages until *done (whoever sets it wakes the loop: _crb_app_modal_wake) or until the program ends */
void _cr_win32_run_until(const BOOL *done);
/* UTF-16, to be freed; never NULL for a string which is not nil */
WCHAR *_cr_win32_wstring(NSString *string);
/* While a loop waits for the user: the console's Ctrl+C ends the program */
void _cr_win32_signals_retain(void);
void _cr_win32_signals_release(void);
/* WM_QUERYENDSESSION of a window: NO if the delegate refuses; the window then has its reason, which the system shows,
   until the delegate has none any more. critical: the program has no say. */
BOOL _cr_win32_session_may_end(HWND hwnd, BOOL critical);
/* WM_ENDSESSION: ends the application and returns when it has saved what it wants to keep */
void _cr_win32_session_ends(void);
/* Takes the reasons away if the delegate has none any more; done twice a second while there is one */
void _cr_win32_session_recheck_refusal(void);
/* ShutdownBlockReasonCreate, or ShutdownBlockReasonDestroy for NULL; the tests put their own in its place (Wine has only
   stubs of them) */
extern void (*_cr_win32_set_block_reason)(HWND hwnd, const WCHAR *reason);
/* The system's settings have changed: reload the theme once the messages have been handled */
void _cr_win32_theme_changed_soon(void);

/* --- CRAbout.m --- */

/* The window class of the About panel and the identifiers of its controls, by which the tests find them */
#define CR_ABOUT_WINDOW_CLASS L"ApeKittenAbout"
enum { CRAboutIconID = 1, CRAboutNameID, CRAboutVersionID, CRAboutCreditsID, CRAboutCopyrightID };
/* The panel, if it is open, takes the colours of the theme there is now */
void _cr_win32_about_theme_changed(void);

/* --- CRAlert.m --- */

/* The dialog of the alert which is shown now, NULL without one */
HWND _cr_win32_alert_window(void);
/* Closes it: the program is ending */
void _cr_win32_alert_abort(void);

#endif /* _WIN32 */

#endif /* APEKITTEN_APPKIT_CRWIN32UI_H */
