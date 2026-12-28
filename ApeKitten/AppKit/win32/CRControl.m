/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The peers of the controls on Windows (backend/_crb_control.h): buttons, popup buttons, sliders, segmented controls,
 * color wells and progress bars are native controls; the spinner, the box's separator and the image view paint
 * themselves. Text fields are in CRTextField.m, the plumbing of the native controls in CRNative.m.
 *
 * A push button with a title is the system's. One with a picture, a round one, one without a frame, a segment and a
 * color well are owner drawn BUTTONs: they keep the keyboard and the notifications of a button.
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "_cr_accessible_name.h"
#import "../_CRContainers.h"
#import "../_CRImage.h"
#import "../_CRModernMenu.h"
#import "../backend/_crb_theme.h"
#import "../backend/_crb_text.h"
#import "../backend/_crb_drawing.h"
#import "../backend/_crb_image.h"
#import "../backend/_crb_toolbar.h"
#include <math.h>

static _CRWin32Control *_cr_control(CRViewPeer peer) {
    _CRWin32View *v = _cr_win32_view(peer);
    return [v isKindOfClass:[_CRWin32Control class]] ? (_CRWin32Control *)v : nil;
}

static CRViewPeer _cr_retain_peer(_CRWin32View *v, void *view) {
    v->view = view;
    return (CRViewPeer)CFBridgingRetain(v);
}

/* What the face of an owner drawn button gets over it, in the text colour: pressed, and under the pointer */
static const double kPressedShade = 0.12, kHoverShade = 0.06;

static void _cr_set_colour(CGContextRef c, CRThemeRGB rgb, double alpha) {
    CGContextSetRGBFillColor(c, rgb.r, rgb.g, rgb.b, alpha);
    CGContextSetRGBStrokeColor(c, rgb.r, rgb.g, rgb.b, alpha);
}

static void _cr_rounded_path(CGContextRef c, CGRect rect, CGFloat radius) {
    CGFloat x0 = rect.origin.x, y0 = rect.origin.y, x1 = x0 + rect.size.width, y1 = y0 + rect.size.height;
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, x0 + radius, y0);
    CGContextAddArc(c, x1 - radius, y0 + radius, radius, -M_PI_2, 0, 0);
    CGContextAddArc(c, x1 - radius, y1 - radius, radius, 0, M_PI_2, 0);
    CGContextAddArc(c, x0 + radius, y1 - radius, radius, M_PI_2, M_PI, 0);
    CGContextAddArc(c, x0 + radius, y0 + radius, radius, M_PI, 3 * M_PI_2, 0);
    CGContextClosePath(c);
}

/* A line of text in the middle of a rectangle */
static void _cr_draw_title(_CRWin32Control *peer, CGContextRef c, NSString *title, CGRect r, CRThemeRGB colour) {
    CRTextLayoutRef layout = _crb_text_create(c, title, _cr_win32_font_family(peer), peer->fontSize, peer->fontBold,
                                              CRTextAlignmentCenter, r.size.width);
    NSSize size = _crb_text_size(layout);
    CGFloat rgba[4] = { colour.r, colour.g, colour.b, 1.0 };
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, r.origin.x, r.origin.y + floor((r.size.height - size.height) / 2));
    _crb_text_draw(layout, c, rgba);
    CGContextRestoreGState(c);
    _crb_text_release(layout);
}

static NSSize _cr_image_points(NSImage *image, CGFloat maxHeight) {
    NSSize s = image.size;
    if (s.height > maxHeight && s.height > 0) {
        s.width = s.width * maxHeight / s.height;
        s.height = maxHeight;
    }
    return s;
}

static void _cr_draw_image(CGContextRef c, NSImage *image, CGRect r) {
    CGImageRef bitmap = [image _copySurfaceForDestination:r.size context:c];
    if (!bitmap) return;
    _crb_draw_image(c, r, bitmap, 1.0);
    CGImageRelease(bitmap);
}

/* A template picture in a colour instead of its own: a copy of its bitmap is tinted */
static void _cr_draw_tinted_image(CGContextRef c, NSImage *image, CGRect r, CRThemeRGB colour) {
    CGImageRef bitmap = [image _copySurfaceForDestination:r.size context:c];
    if (!bitmap) return;
    size_t width = CGImageGetWidth(bitmap), height = CGImageGetHeight(bitmap);
    CGImageRef tinted = _CRImageCreateBlank((int)width, (int)height);
    CGContextRef into = tinted ? _crb_image_context(tinted) : NULL;
    if (into) {
        _crb_draw_image(into, CGRectMake(0, 0, width, height), bitmap, 1.0);
        _CRImageTint(tinted, [NSColor colorWithSRGBRed:colour.r green:colour.g blue:colour.b alpha:1.0]);
        _crb_draw_image(c, r, tinted, 1.0);
    }
    CGImageRelease(tinted);
    CGImageRelease(bitmap);
}

/* A title as a BUTTON takes it: "&" marks an access key, so it is doubled */
static void _cr_set_button_text(HWND hwnd, NSString *title) {
    WCHAR *text = _cr_win32_wstring([title ?: @"" stringByReplacingOccurrencesOfString:@"&" withString:@"&&"]);
    SetWindowTextW(hwnd, text);
    free(text);
}

/* --- Buttons --- */

/* What the BUTTON peers share: a second click comes as a double click, which is a click like the first. An owner drawn
   one is lit while the pointer is over it, as the system's buttons beside it are (the system's draw that themselves). */
@interface _CRWin32ButtonBase : _CRWin32Control {
@public
    NSString *shownTitle; /* what the native control shows now when it is not the whole title (nil: the title) */
    BOOL hovered;         /* the pointer is over the control (only where -tracksHover) */
}
- (void)click;
- (NSString *)fullTitle;     /* the title; nil: the control does not show a title of its own */
- (CGFloat)titleMargin;      /* what the native control keeps free around its title, in points */
- (BOOL)tracksHover;         /* YES: the face shows whether the pointer is over it */
- (NSString *)title:(NSString *)title shownInWidth:(CGFloat)room height:(CGFloat)tall;
@end

@implementation _CRWin32ButtonBase
- (void)click {}
- (NSString *)fullTitle { return nil; }
- (CGFloat)titleMargin { return 16; }
- (BOOL)tracksHover { return ownerDrawn; }

/* Lit under the pointer: from the first move over the control until the system says it left (or the control moved
   away from under it: the items of a toolbar stay centred when the window's width changes) */
- (void)trackHover:(UINT)message {
    if (message == WM_MOUSEMOVE && !hovered && [self tracksHover]) {
        TRACKMOUSEEVENT track = { sizeof(track), TME_LEAVE, hwnd, 0 };
        hovered = TrackMouseEvent(&track) != 0;
        if (hovered) _cr_win32_native_redraw(self);
    } else if (message == WM_WINDOWPOSCHANGED && hovered) {
        POINT p;
        RECT r;
        if (GetCursorPos(&p) && GetWindowRect(hwnd, &r) && !PtInRect(&r, p)) {
            hovered = NO;
            _cr_win32_native_redraw(self);
        }
    } else if (message == WM_MOUSELEAVE && hovered) {
        hovered = NO;
        _cr_win32_native_redraw(self);
    }
}

/* The native BUTTON cuts a title which does not fit at the edge: it shows the beginning of the title and an ellipsis then,
   as AppKit's button does */
- (RECT)nativeRectForFrame:(RECT)frame scale:(double)scale {
    NSString *title = ownerDrawn ? nil : [self fullTitle];
    if (!title.length) return frame;
    CGFloat room = (frame.right - frame.left) / scale - [self titleMargin];
    NSString *shown = [self title:title shownInWidth:room height:(frame.bottom - frame.top) / scale];
    if (![shown isEqualToString:shownTitle ?: title]) {
        shownTitle = [shown isEqualToString:title] ? nil : shown;
        _cr_set_button_text(hwnd, shown);
    }
    return frame;
}

/* What the native control shows of the title in so much room: a line, cut with an ellipsis where it does not fit */
- (NSString *)title:(NSString *)title shownInWidth:(CGFloat)room height:(CGFloat)tall {
    (void)tall;
    NSString *shown = title;
    if (room > 0 && _cr_win32_native_text_size(self, title).width > room) {
        NSUInteger low = 0, high = title.length; /* characters kept: `low` fits */
        while (low < high) {
            NSUInteger middle = (low + high + 1) / 2;
            NSUInteger end = NSMaxRange([title rangeOfComposedCharacterSequenceAtIndex:middle - 1]);
            NSString *candidate = [[title substringToIndex:end] stringByAppendingString:@"\u2026"];
            if (_cr_win32_native_text_size(self, candidate).width <= room) low = middle;
            else high = middle - 1;
        }
        NSUInteger end = low ? NSMaxRange([title rangeOfComposedCharacterSequenceAtIndex:low - 1]) : 0;
        shown = [[title substringToIndex:end] stringByAppendingString:@"\u2026"];
    }
    return shown;
}
- (void)command:(unsigned)code {
    if (code == BN_CLICKED && enabled) [self click];
}
- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    [self trackHover:message];
    if (message == WM_LBUTTONDOWN || message == WM_LBUTTONDBLCLK) {
        *result = _cr_win32_press(self, WM_LBUTTONDOWN, wparam, lparam);
        return YES;
    }
    return NO;
}
/* Return presses the button which has the focus (there is no dialog manager to do it) */
- (BOOL)nativeKey:(WPARAM)key {
    if (key != VK_RETURN || !enabled) return NO;
    [self click];
    return YES;
}
- (BOOL)keepsKeyEscape:(BOOL)escape {
    return !escape;
}
@end

/* The label of a toolbar item with a picture (macOS, measured): a 14 pt line, its bottom 5 pt above the item's */
enum { kToolbarLabelHeight = 14, kToolbarLabelBottom = 5 };

@interface _CRWin32Button : _CRWin32ButtonBase {
@public
    NSString *title;
    NSImage *image;
    BOOL circular, frameless, isDefault;
    BOOL pictureMark; /* it stands for a check box or radio button whose mark is the picture */
    BOOL on;          /* it looks pressed */
    /* a button of a toolbar: flat, lit under the pointer, a picture above the label */
    BOOL toolbarItem, pictureAbove, selected;
    __unsafe_unretained NSToolbar *selects; /* a click selects the item `identifier` in it */
    NSString *identifier;
}
@end

@implementation _CRWin32Button

- (void)click {
    NSToolbar *toolbar = selects; /* the action may take the button away */
    NSString *item = identifier;
    if (view) [(__bridge NSButton *)view _peerClicked];
    if (toolbar && item) toolbar.selectedItemIdentifier = item;
}

/* (Return is not a click of a check box) */
- (BOOL)nativeKey:(WPARAM)key { return pictureMark ? NO : [super nativeKey:key]; }
- (BOOL)keepsKeyEscape:(BOOL)escape { return pictureMark ? NO : [super keepsKeyEscape:escape]; }

/* A toolbar's button is lit while the pointer is over it, and so is an owner drawn button with a frame (one without
   a frame stays as it is, as AppKit's borderless button does) */
- (BOOL)tracksHover {
    return toolbarItem || (ownerDrawn && !frameless);
}

/* As macOS draws the items of a preferences toolbar: the selected one is on a grey rounded background, its label and
   its template picture in the accent colour; a window which is not key shows no accent and greys the labels and
   template pictures of all of them. Other pictures keep their colours. */
- (void)paintToolbarItem:(CGContextRef)c width:(CGFloat)w height:(CGFloat)h state:(UINT)state {
    const CRTheme *theme = _crb_theme();
    CGRect face = CGRectMake(0.5, 0.5, w - 1, h - 1);
    CRThemeRGB text = theme->windowForeground, accent = theme->accentBackground;
    BOOL pressed = (state & ODS_SELECTED) != 0;
    _CRWin32Window *host = _cr_win32_view_window(self);
    BOOL active = host && host->active;
    BOOL accented = selected && active;
    if (selected || pressed || hovered) {
        _cr_rounded_path(c, face, 8);
        if (selected) _cr_set_colour(c, text, theme->dark ? 0.11 : 0.09);
        else _cr_set_colour(c, text, pressed ? 0.14 : 0.07);
        CGContextFillPath(c);
    }
    if (accented) text = accent;
    CGContextSaveGState(c);
    if (!active) CGContextSetAlpha(c, 0.5); /* (the label's; the picture sets its own below) */
    if (image && pictureAbove) {
        /* as AppKit's: the picture (the whole canvas, at its size in points) flush with the top, the label's line
           5 pt above the bottom, overlapping the canvas' lower padding by 3 */
        NSSize picture = image.size;
        CGFloat top = 0;
        CGRect at = CGRectMake(floor((w - picture.width) / 2), top, picture.width, picture.height);
        CGContextSaveGState(c);
        if (!image.isTemplate) CGContextSetAlpha(c, 1.0);
        if (accented && image.isTemplate) _cr_draw_tinted_image(c, image, at, accent);
        else _cr_draw_image(c, image, at);
        CGContextRestoreGState(c);
        if (title.length) {
            _cr_draw_title(self, c, title, CGRectMake(0, h - kToolbarLabelBottom - kToolbarLabelHeight, w, kToolbarLabelHeight), text);
        }
    } else if (title.length) {
        _cr_draw_title(self, c, title, CGRectMake(0, 0, w, h), text);
    }
    CGContextRestoreGState(c);
    if ((state & ODS_FOCUS) && !(state & ODS_NOFOCUSRECT)) {
        _cr_rounded_path(c, CGRectInset(face, 2, 2), 6);
        _cr_set_colour(c, accent, 1.0);
        CGContextSetLineWidth(c, 1);
        CGContextStrokePath(c);
    }
}

/* The style follows what the button shows. (The system's push button cannot stay pressed: it forgets that with the next click,
   and does not show it while it is disabled) */
- (void)restyle {
    ownerDrawn = image != nil || circular || frameless || on;
    DWORD type = ownerDrawn ? BS_OWNERDRAW : (isDefault ? BS_DEFPUSHBUTTON : BS_PUSHBUTTON);
    SendMessageW(hwnd, BM_SETSTYLE, type, TRUE);
    _cr_set_button_text(hwnd, title);
    shownTitle = nil;
    _cr_win32_native_redraw(self);
    _cr_win32_control_changed(self);
}

- (NSString *)fullTitle { return title; }

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    NSSize text = title.length ? _cr_win32_native_text_size(self, title) : NSZeroSize;
    double line, ascent;
    _cr_win32_font_metrics(self, &line, &ascent);
    /* as AppKit's push button (24 at 13 points) and as the text field here: 8 more than its line of 16 at 13 points,
       and never less than this font's line and the edges need */
    int asMac = (int)(fontSize * 16 / 13 + 0.5) + 8;
    int h = (int)ceil(line) + 4 > asMac ? (int)ceil(line) + 4 : asMac, w;
    if (h < 24) h = 24;
    if (toolbarItem) {
        if (image && pictureAbove) {
            /* AppKit's preferences item (measured): 32 pt canvas + 14 pt label line - 3 overlap + 5 below = 48 high; at
               least 55 wide, 12 wider than its label */
            NSSize picture = image.size;
            w = (int)ceil(text.width) + 12;
            if (w < 55) w = 55;
            if (w < (int)ceil(picture.width)) w = (int)ceil(picture.width);
            h = (int)ceil(picture.height) + (title.length ? kToolbarLabelHeight - 3 : 0) + kToolbarLabelBottom - (title.length ? 0 : 3);
        } else {
            w = (int)ceil(text.width) + 18;
            if (w < h) w = h;
            h = (int)ceil(line) + 12;
        }
    } else if (circular) {
        w = (int)text.width + 10;
        if (w < h) w = h;
        h = w;
    } else if (image && pictureMark) {
        NSSize picture = image.size;
        h = (int)ceil(fmax(line + 2, fmax(picture.height, 20))); /* (20: a check box) */
        w = (int)ceil(picture.width) + (title.length ? 6 + (int)text.width + 2 : 0);
    } else if (pictureMark) { /* the picture was removed: only the title */
        h = (int)ceil(fmax(line + 2, 20));
        w = title.length ? (int)text.width + 2 : 0;
    } else if (image) {
        NSSize picture = _cr_image_points(image, 32);
        if (h < (int)ceil(picture.height) + 8) h = (int)ceil(picture.height) + 8;
        w = (int)ceil(picture.width) + (title.length ? 6 + (int)text.width : 0) + 12;
    } else {
        w = (int)text.width + 24;
        if (!frameless && title.length && w < 75) w = 75; /* the width of a button of Windows */
    }
    *minimum = *natural = vertical ? h : w;
}

- (int)baselineForNaturalHeight:(int)natural {
    double line, ascent;
    _cr_win32_font_metrics(self, &line, &ascent);
    return (int)((natural - line) / 2 + ascent + 0.5);
}

- (void)paintFace:(CGContextRef)c width:(CGFloat)w height:(CGFloat)h state:(UINT)state {
    const CRTheme *theme = _crb_theme();
    BOOL pressed = (state & ODS_SELECTED) != 0;
    CGRect face = CGRectMake(0.5, 0.5, w - 1, h - 1);
    CRThemeRGB text = theme->windowForeground;
    if (toolbarItem) {
        [self paintToolbarItem:c width:w height:h state:state];
        return;
    }
    if (!frameless) {
        _cr_rounded_path(c, face, circular ? (h - 1) / 2 : 4);
        if (isDefault) {
            _cr_set_colour(c, theme->accentBackground, 1.0);
            text = theme->accentForeground;
        } else {
            _cr_set_colour(c, theme->viewBackground, 1.0);
        }
        CGContextFillPath(c);
        _cr_rounded_path(c, face, circular ? (h - 1) / 2 : 4);
        _cr_set_colour(c, theme->windowForeground, 0.25);
        CGContextSetLineWidth(c, 1);
        CGContextStrokePath(c);
    }
    /* pressed or on: darker; under the pointer: a little darker (a button with no frame stays as it is then) */
    if ((pressed && !pictureMark) || on || (hovered && enabled && !frameless)) {
        _cr_rounded_path(c, face, circular ? (h - 1) / 2 : 4);
        _cr_set_colour(c, theme->windowForeground, pressed || on ? kPressedShade : kHoverShade);
        CGContextFillPath(c);
    }
    if (image) {
        NSSize picture = _cr_image_points(image, pictureMark ? h : h - 6);
        CGFloat textWidth = title.length ? _cr_win32_native_text_size(self, title).width + 2 : 0;
        CGFloat total = picture.width + (textWidth > 0 ? 6 + textWidth : 0);
        CGFloat left = pictureMark ? 0 : floor((w - total) / 2);
        _cr_draw_image(c, image, CGRectMake(left, floor((h - picture.height) / 2), picture.width, picture.height));
        if (textWidth > 0) {
            _cr_draw_title(self, c, title, CGRectMake(left + picture.width + 6, 0, textWidth, h), text);
        }
    } else if (title.length) {
        /* (the title of a check box whose picture was removed begins at the leading edge) */
        CGFloat room = pictureMark ? fmin(w, _cr_win32_native_text_size(self, title).width + 2) : w;
        _cr_draw_title(self, c, title, CGRectMake(0, 0, room, h), text);
    }
    if ((state & ODS_FOCUS) && !(state & ODS_NOFOCUSRECT)) {
        _cr_rounded_path(c, CGRectInset(face, 2, 2), 3);
        _cr_set_colour(c, theme->accentBackground, 1.0);
        CGContextSetLineWidth(c, 1);
        CGContextStrokePath(c);
    }
}

@end

/* Check boxes and radio buttons keep their state in the control; the radio buttons of a group form a ring */
@interface _CRWin32Check : _CRWin32ButtonBase {
@public
    BOOL radio;
    BOOL toggles; /* a radio button which a click switches off too */
    BOOL takingFocus; /* a radio button of Windows sends a click when it gets the focus: that is none here */
    NSString *title;
    __unsafe_unretained _CRWin32Check *next;
}
@end

@implementation _CRWin32Check

- (void)dealloc {
    [self leaveGroup];
}

- (void)leaveGroup {
    if (next == self) return;
    _CRWin32Check *previous = next;
    while (previous->next != self) previous = previous->next;
    previous->next = next;
    next = self;
}

- (BOOL)isOn {
    return SendMessageW(hwnd, BM_GETCHECK, 0, 0) == BST_CHECKED;
}

- (void)setOn:(BOOL)on {
    SendMessageW(hwnd, BM_SETCHECK, on ? BST_CHECKED : BST_UNCHECKED, 0);
    if (!on || !radio) return;
    for (_CRWin32Check *other = next; other != self; other = other->next) {
        SendMessageW(other->hwnd, BM_SETCHECK, BST_UNCHECKED, 0);
    }
}

- (void)click {
    [self setOn:radio && !toggles ? YES : ![self isOn]];
    if (view) [(__bridge NSButton *)view _peerClicked];
}

/* The size of the title broken into lines at the spaces, as the native control breaks it (DT_WORDBREAK), no wider
   than `room` points except for a word which is wider by itself (in points) */
- (NSSize)wrappedTitleSize:(CGFloat)room {
    double scale = _cr_win32_peer_scale(self);
    _cr_win32_native_apply_font(self, scale);
    WCHAR *string = _cr_win32_wstring(title ?: @"");
    HDC dc = GetDC(NULL);
    HGDIOBJ old = SelectObject(dc, font ? (HGDIOBJ)font : GetStockObject(DEFAULT_GUI_FONT));
    RECT r = { 0, 0, (LONG)floor(room * scale), 0 };
    if (string) DrawTextW(dc, string, -1, &r, DT_CALCRECT | DT_WORDBREAK | DT_NOPREFIX);
    SelectObject(dc, old);
    ReleaseDC(NULL, dc);
    free(string);
    return NSMakeSize(ceil(r.right / scale), ceil(r.bottom / scale));
}

/* As AppKit's check box and radio button: the control wants its title in one line, and a title which is wider than
   the room it is given breaks into lines at its spaces, the control as high as its lines. As on GTK (whose check
   button has a wrapping label) its minimum width is that of its widest word. */
- (BOOL)heightDependsOnWidth {
    return title.length > 0;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    NSSize text = _cr_win32_native_text_size(self, title ?: @"");
    int margin = (int)[self titleMargin]; /* the box, the gap, the edge */
    if (vertical) {
        if (title.length && forSize > 0 && forSize - margin < text.width) {
            text.height = [self wrappedTitleSize:forSize - margin].height;
        }
        int h = (int)ceil(text.height) + 2;
        if (h < 20) h = 20;
        *minimum = *natural = h;
        return;
    }
    if (!title.length) {
        *minimum = *natural = 13 + 2;
        return;
    }
    *natural = margin + (int)text.width;
    CGFloat widest = 0;
    for (NSString *word in [title componentsSeparatedByString:@" "]) {
        CGFloat w = _cr_win32_native_text_size(self, word).width;
        if (w > widest) widest = w;
    }
    *minimum = margin + (int)ceil(widest);
    if (*minimum > *natural) *minimum = *natural;
}

/* In a frame which holds all of its lines the native control breaks the title (BS_MULTILINE), its box beside the
   first line (BS_TOP); else it shows one line, cut with an ellipsis */
- (NSString *)title:(NSString *)full shownInWidth:(CGFloat)room height:(CGFloat)tall {
    NSSize line = _cr_win32_native_text_size(self, full);
    BOOL lines = NO;
    NSString *shown = nil;
    if (room > 0 && line.width > room) {
        NSSize wrapped = [self wrappedTitleSize:room];
        if (wrapped.width <= room + 0.5 && wrapped.height + 2 <= tall + 0.5) {
            lines = YES;
            shown = full;
        }
    }
    LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
    LONG_PTR wanted = lines ? (style | BS_TOP) : (style & ~(LONG_PTR)BS_TOP);
    if (wanted != style) {
        SetWindowLongPtrW(hwnd, GWL_STYLE, wanted);
        InvalidateRect(hwnd, NULL, TRUE);
    }
    return shown ?: [super title:full shownInWidth:room height:tall];
}

- (NSString *)fullTitle { return title; }
- (CGFloat)titleMargin { return 13 + 8 + 2; } /* the box, the gap and the edge */

- (int)baselineForNaturalHeight:(int)natural {
    double line, ascent;
    _cr_win32_font_metrics(self, &line, &ascent);
    return (int)((natural - line) / 2 + ascent + 0.5);
}

/* (Space is the control's own; Return is not a click of a check box) */
- (BOOL)nativeKey:(WPARAM)key {
    BOOL forward = key == VK_DOWN || key == VK_RIGHT;
    if (!radio || (!forward && key != VK_UP && key != VK_LEFT)) return NO;
    return _cr_win32_group_key(self, forward, YES, YES);
}

- (NSArray<_CRWin32Control *> *)groupByPlace {
    if (!radio) return nil;
    NSMutableArray<_CRWin32Control *> *group = [NSMutableArray arrayWithObject:self];
    for (_CRWin32Check *other = next; other != self; other = other->next) [group addObject:other];
    [group sortUsingComparator:^NSComparisonResult(_CRWin32Control *a, _CRWin32Control *b) {
        int d = a->y != b->y ? a->y - b->y : a->x - b->x;
        return d < 0 ? NSOrderedAscending : d > 0 ? NSOrderedDescending : NSOrderedSame;
    }];
    return group;
}
- (BOOL)isChosen { return [self isOn]; }
- (void)choose { [self click]; }

- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    if (message == WM_SETFOCUS) takingFocus = YES;
    else if (message == WM_KEYDOWN || message == WM_LBUTTONDOWN || message == WM_LBUTTONDBLCLK) takingFocus = NO;
    return [super nativeMessage:message wparam:wparam lparam:lparam result:result];
}
- (void)command:(unsigned)code {
    if (!takingFocus) [super command:code];
}
- (BOOL)keepsKeyEscape:(BOOL)escape {
    (void)escape;
    return NO;
}

@end

static _CRWin32Button *_cr_button_peer(CRViewPeer peer) {
    _CRWin32View *v = _cr_win32_view(peer);
    return [v isKindOfClass:[_CRWin32Button class]] ? (_CRWin32Button *)v : nil;
}

static _CRWin32Check *_cr_check_peer(CRViewPeer peer) {
    _CRWin32View *v = _cr_win32_view(peer);
    return [v isKindOfClass:[_CRWin32Check class]] ? (_CRWin32Check *)v : nil;
}

CRViewPeer _crb_button_create(void *view) {
    _CRWin32Button *b = [[_CRWin32Button alloc] init];
    _cr_win32_native_create(b, L"BUTTON", BS_PUSHBUTTON | WS_TABSTOP, 0);
    return _cr_retain_peer(b, view);
}

CRViewPeer _crb_check_create(void *view, BOOL radio) {
    _CRWin32Check *b = [[_CRWin32Check alloc] init];
    b->radio = radio;
    b->next = b;
    /* (a title which does not fit in one line is broken into lines where the frame holds them) */
    _cr_win32_native_create(b, L"BUTTON", (radio ? BS_RADIOBUTTON : BS_CHECKBOX) | BS_MULTILINE | WS_TABSTOP, 0);
    return _cr_retain_peer(b, view);
}

void _crb_button_perform_click(CRViewPeer peer) {
    if (!peer) return;
    _CRWin32View *v = _cr_win32_view(peer);
    if (![v isKindOfClass:[_CRWin32ButtonBase class]]) return;
    _CRWin32ButtonBase *b = (_CRWin32ButtonBase *)v; /* kept while its action runs */
    if (b->enabled) [b click];
}

void _crb_button_set_label(CRViewPeer peer, NSString *label) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b) return;
    b->title = [label copy];
    b->image = nil;
    [b restyle];
}

void _crb_button_set_circular(CRViewPeer peer, BOOL circular) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b || b->circular == circular) return;
    b->circular = circular;
    [b restyle];
}

void _crb_button_set_framed(CRViewPeer peer, BOOL framed) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b || b->frameless == !framed) return;
    b->frameless = !framed;
    [b restyle];
}

void _crb_button_set_picture_mark(CRViewPeer peer) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b) return;
    b->pictureMark = b->frameless = YES;
    [b restyle];
}

void _crb_button_set_on(CRViewPeer peer, BOOL on) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b || b->on == on) return;
    b->on = on;
    [b restyle];
}

void _crb_button_set_default(CRViewPeer peer, BOOL isDefault) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b || b->isDefault == isDefault) return;
    b->isDefault = isDefault;
    [b restyle];
}

void _crb_button_set_content(CRViewPeer peer, NSImage *image, NSString *title) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b) return;
    b->image = image;
    b->title = [title copy];
    [b restyle];
}

/* (The text of the native control is both what it draws and its name: a title which is not shown is not in it, and is
   given as the name of the control) */
void _crb_check_set_title(CRViewPeer peer, NSString *title, BOOL shown) {
    _CRWin32Check *b = _cr_check_peer(peer);
    if (!b) return;
    b->title = shown ? [title copy] : @"";
    b->shownTitle = nil;
    _cr_set_button_text(b->hwnd, b->title);
    WCHAR *name = !shown && title.length ? _cr_win32_wstring(title) : NULL;
    _cr_accessible_set_name(b->hwnd, name);
    free(name);
    _cr_win32_control_changed(b);
}

void _crb_button_set_highlighted(CRViewPeer peer, BOOL highlighted) {
    if (peer) SendMessageW(_cr_win32_view(peer)->hwnd, BM_SETSTATE, highlighted ? TRUE : FALSE, 0);
}

BOOL _crb_check_is_on(CRViewPeer peer) {
    return [_cr_check_peer(peer) isOn];
}

void _crb_check_set_on(CRViewPeer peer, BOOL radio, BOOL on, BOOL notify) {
    (void)radio;
    _CRWin32Check *b = _cr_check_peer(peer);
    if (!b || [b isOn] == on) return;
    [b setOn:on];
    /* the switching off of a radio button is not reported (the control asks for that) */
    if (notify && (on || !b->radio) && b->view) [(__bridge NSButton *)b->view _peerClicked];
}

/* Only a check box of the style BS_3STATE has the mark; one gets it with its first mixed state (a radio button of Windows has
   none) */
void _crb_check_set_mixed(CRViewPeer peer, BOOL mixed) {
    _CRWin32Check *b = _cr_check_peer(peer);
    if (!b || b->radio) return;
    LRESULT shown = SendMessageW(b->hwnd, BM_GETCHECK, 0, 0);
    if (mixed == (shown == BST_INDETERMINATE)) return;
    if (mixed) {
        DWORD style = (DWORD)GetWindowLongPtrW(b->hwnd, GWL_STYLE) & 0xffff;
        SendMessageW(b->hwnd, BM_SETSTYLE, (style & ~(DWORD)BS_TYPEMASK) | BS_3STATE, TRUE);
    }
    SendMessageW(b->hwnd, BM_SETCHECK, mixed ? BST_INDETERMINATE : BST_UNCHECKED, 0);
}

void _crb_radio_join(CRViewPeer peer, CRViewPeer leader) {
    _CRWin32Check *b = _cr_check_peer(peer), *other = leader ? _cr_check_peer(leader) : nil;
    if (!b) return;
    [b leaveGroup];
    if (!other || other == b) return;
    b->next = other->next;
    other->next = b;
    /* one is on: the group's, if it has one */
    if ([b isOn]) [b setOn:YES];
}

void _crb_radio_set_toggles(CRViewPeer peer) {
    _CRWin32Check *b = _cr_check_peer(peer);
    if (b) b->toggles = YES;
}

/* --- The looks of a toolbar's buttons (backend/_crb_toolbar.h) --- */

void _crb_toolbar_style_button(CRViewPeer peer) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b) return;
    b->toolbarItem = YES;
    b->frameless = YES;
    b->fontSize = 11; /* the label of a toolbar item, as AppKit's (not the 13 pt of a button) */
    b->fontScale = 0; /* (the font is made again) */
    [b restyle];
}

BOOL _crb_toolbar_button_set_picture(CRViewPeer peer, NSImage *image, NSString *label) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b || !image) return NO;
    b->image = image;
    b->title = [label copy];
    b->pictureAbove = YES;
    [b restyle];
    return YES;
}

void _crb_toolbar_button_selects(CRViewPeer peer, NSToolbar *toolbar, NSString *identifier) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b) return;
    b->selects = toolbar;
    b->identifier = [identifier copy];
}

void _crb_toolbar_item_set_selected(CRViewPeer peer, BOOL selected) {
    _CRWin32Button *b = _cr_button_peer(peer);
    if (!b) return;
    b->selected = selected;
    _cr_win32_native_redraw(b);
}

/* --- Popup button: a drop down list --- */

#define CR_POPUP_ROWS 12

@interface _CRWin32Popup : _CRWin32Control
@end

@implementation _CRWin32Popup

/* The height of the closed control, in pixels: that of the selection and the frame. The system does not make it
   lower than its font needs, so it can be taller than the frame the program gave (21 pt in a container of
   20, for example): it then reaches out of the frame, which the clip of the container must not cut (clipTolerance). */
- (int)closedHeight {
    return (int)SendMessageW(hwnd, CB_GETITEMHEIGHT, (WPARAM)-1, 0) + 6;
}

/* A few points which the closed control reaches out of its container are not clipped, as AppKit's views are not */
- (int)clipTolerance {
    return 4;
}

- (void)command:(unsigned)code {
    if (code == CBN_CLOSEUP) _cr_win32_popup_closed(self);
    if (code == CBN_SELCHANGE && view) [(__bridge NSPopUpButton *)view _peerSelectionChanged];
}

/* The list as a modern menu; NO: the system's is to open. button: the one which is down, 0: a key opens it. */
- (BOOL)showModernList:(unsigned)button {
    NSPopUpButton *popup = view ? (__bridge NSPopUpButton *)view : nil; /* (its action may let it go) */
    return [popup _showModernMenu:button];
}

- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    *result = 0;
    if (_CRModernMenusInUse()) {
        switch (message) {
            case WM_LBUTTONDOWN:
            case WM_LBUTTONDBLCLK:
                /* (a modern list needs no focus: only a button which takes it by a click gets it) */
                if (_cr_win32_click_takes_focus(self)) SetFocus(hwnd);
                if ([self showModernList:CRButtonPrimary]) return YES;
                break;
            case CB_SHOWDROPDOWN: /* from another program, which reads the screen: it does not wait for the choice */
                if (!wparam || !PostMessageW(hwnd, CR_WM_SHOW_LIST, 0, 0)) break;
                *result = TRUE;
                return YES;
            case CR_WM_SHOW_LIST:
                [self showModernList:0];
                return YES;
        }
    }
    return _cr_win32_popup_borrows_focus(self, message, wparam, lparam, result);
}

/* The list which is open has the keys */
- (BOOL)keyGoesToControl {
    return SendMessageW(hwnd, CB_GETDROPPEDSTATE, 0, 0) != 0;
}

/* Space opens the list, as F4 and Alt with an arrow do (the arrow keys choose without it) */
- (BOOL)nativeKey:(WPARAM)key {
    BOOL alt = GetKeyState(VK_MENU) < 0;
    if ((key == VK_F4 && !alt) || ((key == VK_DOWN || key == VK_UP) && alt)) return [self showModernList:0];
    if (key != VK_SPACE) return NO;
    MSG msg;
    PeekMessageW(&msg, hwnd, WM_CHAR, WM_CHAR, PM_REMOVE); /* else the list looks for an item with a space */
    if (![self showModernList:0]) SendMessageW(hwnd, CB_SHOWDROPDOWN, TRUE, 0);
    return YES;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    _cr_win32_native_apply_font(self, _cr_win32_peer_scale(self));
    if (vertical) {
        *minimum = *natural = (int)ceil([self closedHeight] / fontScale);
        return;
    }
    double widest = 20;
    int count = (int)SendMessageW(hwnd, CB_GETCOUNT, 0, 0);
    for (int i = 0; i < count; i++) {
        int length = (int)SendMessageW(hwnd, CB_GETLBTEXTLEN, (WPARAM)i, 0);
        if (length <= 0) continue;
        WCHAR *text = calloc((size_t)length + 1, sizeof(WCHAR));
        if (!text) continue;
        SendMessageW(hwnd, CB_GETLBTEXT, (WPARAM)i, (LPARAM)text);
        HDC dc = GetDC(NULL);
        HGDIOBJ old = SelectObject(dc, font);
        SIZE size = { 0, 0 };
        GetTextExtentPoint32W(dc, text, (int)wcslen(text), &size);
        SelectObject(dc, old);
        ReleaseDC(NULL, dc);
        free(text);
        if (size.cx / fontScale > widest) widest = size.cx / fontScale;
    }
    *minimum = 40;
    *natural = (int)ceil(widest) + 32; /* the margins and the arrow */
}

- (int)baselineForNaturalHeight:(int)natural {
    double line, ascent;
    _cr_win32_font_metrics(self, &line, &ascent);
    return (int)((natural - line) / 2 + ascent + 0.5);
}

/* The window of a combo box includes its list; the closed control sits in the middle of the frame */
- (RECT)nativeRectForFrame:(RECT)frame scale:(double)scale {
    (void)scale;
    int closed = [self closedHeight];
    frame.top += (frame.bottom - frame.top - closed) / 2;
    frame.bottom = frame.top + closed + CR_POPUP_ROWS * (int)SendMessageW(hwnd, CB_GETITEMHEIGHT, 0, 0);
    return frame;
}

- (BOOL)keepsKeyEscape:(BOOL)escape {
    (void)escape;
    return SendMessageW(hwnd, CB_GETDROPPEDSTATE, 0, 0) != 0;
}

@end

CRViewPeer _crb_popup_create(void *view) {
    _CRWin32Popup *p = [[_CRWin32Popup alloc] init];
    _cr_win32_native_create(p, L"COMBOBOX", CBS_DROPDOWNLIST | WS_VSCROLL | WS_TABSTOP, 0);
    return _cr_retain_peer(p, view);
}

NSInteger _crb_popup_selected(CRViewPeer peer) {
    LRESULT i = SendMessageW(_cr_control(peer)->hwnd, CB_GETCURSEL, 0, 0);
    return i == CB_ERR ? -1 : (NSInteger)i;
}

void _crb_popup_add(CRViewPeer peer, NSString *title, BOOL first) {
    _CRWin32Control *p = _cr_control(peer);
    WCHAR *text = _cr_win32_wstring(title ?: @"");
    SendMessageW(p->hwnd, CB_ADDSTRING, 0, (LPARAM)text);
    free(text);
    if (first) SendMessageW(p->hwnd, CB_SETCURSEL, 0, 0);
    _cr_win32_control_changed(p);
}

void _crb_popup_remove_all(CRViewPeer peer, NSUInteger count) {
    (void)count;
    _CRWin32Control *p = _cr_control(peer);
    SendMessageW(p->hwnd, CB_RESETCONTENT, 0, 0);
    _cr_win32_control_changed(p);
}

/* (the combo box tells of the user's choices only: a choice in the modern list comes from here) */
void _crb_popup_select(CRViewPeer peer, NSInteger index) {
    _CRWin32Control *p = _cr_control(peer);
    NSInteger before = _crb_popup_selected(peer);
    SendMessageW(p->hwnd, CB_SETCURSEL, (WPARAM)index, 0);
    if (p->view && _crb_popup_selected(peer) != before) [(__bridge NSPopUpButton *)p->view _peerSelectionChanged];
}

/* --- Slider: a trackbar, whose whole numbers stand for the range --- */

#define CR_SLIDER_STEPS 10000

@interface _CRWin32Slider : _CRWin32Control {
@public
    double low, high, value;
    BOOL vertical;
    int thickness; /* the length of the thumb, across the track */
}
@end

@implementation _CRWin32Slider

/* The position of a trackbar grows downwards: the maximum of a vertical slider is at the top */
- (void)showValue {
    double part = high > low ? (value - low) / (high - low) : 0;
    part = part < 0 ? 0 : part > 1 ? 1 : part;
    int position = (int)(part * CR_SLIDER_STEPS + 0.5);
    SendMessageW(hwnd, TBM_SETPOS, TRUE, vertical ? CR_SLIDER_STEPS - position : position);
}

- (void)scrolled:(unsigned)code {
    (void)code;
    int position = (int)SendMessageW(hwnd, TBM_GETPOS, 0, 0);
    if (vertical) position = CR_SLIDER_STEPS - position;
    double part = (double)position / CR_SLIDER_STEPS;
    double now = low + part * (high - low);
    /* the end of a drag repeats the last position */
    double was = high > low ? (value - low) / (high - low) : 0;
    if ((int)(was * CR_SLIDER_STEPS + 0.5) == position) return;
    value = now;
    if (view) [(__bridge NSSlider *)view _peerValueChanged];
}

/* Scrolling over a slider does not move it: the view gets the event (the window's input does that) */
- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    if (message == WM_MOUSEWHEEL || message == WM_MOUSEHWHEEL) {
        SendMessageW(GetParent(hwnd), message, wparam, lparam);
        *result = 0;
        return YES;
    }
    if (message == WM_LBUTTONDOWN) {
        *result = _cr_win32_press(self, message, wparam, lparam);
        return YES;
    }
    return NO;
}

/* The keys of a trackbar, with steps which fit the range: the program may take whole numbers from the value */
- (BOOL)nativeKey:(WPARAM)key {
    double step = _CRSliderStep(low, high), page = MAX(step, (high - low) / 10), now = value;
    if (vertical) step = -step, page = -page; /* (the maximum is at the top) */
    switch (key) {
        case VK_RIGHT:
        case VK_DOWN: now += step; break;
        case VK_LEFT:
        case VK_UP: now -= step; break;
        case VK_NEXT: now += page; break;
        case VK_PRIOR: now -= page; break;
        case VK_HOME: now = vertical ? high : low; break;
        case VK_END: now = vertical ? low : high; break;
        default: return NO;
    }
    now = now < low ? low : now > high ? high : now;
    if (now == value) return YES;
    value = now;
    [self showValue];
    if (view) [(__bridge NSSlider *)view _peerValueChanged];
    return YES;
}

- (void)measureVertical:(BOOL)measureVertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    if (measureVertical == vertical) {
        *minimum = 40;
        *natural = 150;
    } else {
        *minimum = *natural = thickness;
    }
}

- (void)fontChanged {
    /* (the thumb follows the scale of the monitor) */
    SendMessageW(hwnd, TBM_SETTHUMBLENGTH, (WPARAM)(thickness * fontScale + 0.5), 0);
}

/* A trackbar has its thumb at a distance of its own from its top, or its left edge, and needs a margin around it: its
   window is placed so that the thumb is in the middle of the frame, and may reach over the frame */
- (RECT)nativeRectForFrame:(RECT)frame scale:(double)scale {
    RECT thumb = { 0 };
    SendMessageW(hwnd, TBM_GETTHUMBRECT, 0, (LPARAM)&thumb);
    int least = (int)((thickness + 8) * scale + 0.5);
    if (vertical) {
        int across = frame.right - frame.left > least ? frame.right - frame.left : least;
        frame.left = (frame.left + frame.right) / 2 - (thumb.left + thumb.right) / 2;
        frame.right = frame.left + across;
    } else {
        int across = frame.bottom - frame.top > least ? frame.bottom - frame.top : least;
        frame.top = (frame.top + frame.bottom) / 2 - (thumb.top + thumb.bottom) / 2;
        frame.bottom = frame.top + across;
    }
    return frame;
}

@end

static _CRWin32Slider *_cr_slider(CRViewPeer peer) {
    return (_CRWin32Slider *)_cr_win32_view(peer);
}

CRViewPeer _crb_slider_create(void *view) {
    _CRWin32Slider *s = [[_CRWin32Slider alloc] init];
    s->high = 100;
    s->thickness = 16;
    _cr_win32_native_create(s, TRACKBAR_CLASSW,
                            TBS_HORZ | TBS_BOTH | TBS_NOTICKS | TBS_FIXEDLENGTH | WS_TABSTOP, 0);
    SendMessageW(s->hwnd, TBM_SETRANGEMIN, FALSE, 0);
    SendMessageW(s->hwnd, TBM_SETRANGEMAX, TRUE, CR_SLIDER_STEPS);
    SendMessageW(s->hwnd, TBM_SETLINESIZE, 0, CR_SLIDER_STEPS / 100);
    SendMessageW(s->hwnd, TBM_SETPAGESIZE, 0, CR_SLIDER_STEPS / 10);
    [s fontChanged];
    return _cr_retain_peer(s, view);
}

void _crb_slider_set_thickness(CRViewPeer peer, int thickness) {
    _CRWin32Slider *s = _cr_slider(peer);
    if (s->thickness == thickness) return;
    s->thickness = thickness;
    [s fontChanged];
    _cr_win32_control_changed(s);
}

void _crb_slider_set_vertical(CRViewPeer peer, BOOL vertical) {
    _CRWin32Slider *s = _cr_slider(peer);
    s->vertical = vertical;
    LONG_PTR style = GetWindowLongPtrW(s->hwnd, GWL_STYLE);
    style = vertical ? style | TBS_VERT : style & ~(LONG_PTR)TBS_VERT;
    SetWindowLongPtrW(s->hwnd, GWL_STYLE, style);
    SendMessageW(s->hwnd, TBM_SETRANGEMAX, TRUE, CR_SLIDER_STEPS);
    [s showValue];
    _cr_win32_control_changed(s);
}

void _crb_slider_set_range(CRViewPeer peer, double low, double high, double value) {
    _CRWin32Slider *s = _cr_slider(peer);
    s->low = low;
    s->high = high;
    s->value = value < low ? low : value > high ? high : value;
    [s showValue];
}

void _crb_slider_set_value(CRViewPeer peer, double value) {
    _CRWin32Slider *s = _cr_slider(peer);
    s->value = value < s->low ? s->low : value > s->high ? s->high : value;
    [s showValue];
}

double _crb_slider_value(CRViewPeer peer) {
    return _cr_slider(peer)->value;
}

/* --- Segmented control: a button for each segment, next to each other --- */

@class _CRWin32Segmented;

/* What macOS draws for a rounded segmented control (measured, see paintRoundedFace) */
static const CGFloat _CRWin32SegmentRadius = 6, _CRWin32SegmentFill = 0.078, _CRWin32SeparatorAlpha = 0.22;

@interface _CRWin32Segment : _CRWin32ButtonBase {
@public
    __unsafe_unretained _CRWin32Segmented *group;
    NSInteger index;
    BOOL on, segmentEnabled;
    NSString *label;
    NSImage *image;
    CGFloat wanted; /* 0: as wide as it needs */
    HWND tooltip;
    BOOL tooltipDark; /* it has the dark look */
}
@end

@interface _CRWin32Segmented : _CRWin32Control {
@public
    void *control;
    BOOL selectOne;
    BOOL square; /* NSSegmentStyleSmallSquare: a frame and square corners */
}
@end

@implementation _CRWin32Segment

- (void)dealloc {
    if (tooltip) DestroyWindow(tooltip);
}

- (void)themeChanged {
    _cr_win32_give_dark_look(tooltip, &tooltipDark);
}

- (void)setOn:(BOOL)value {
    if (on == value) return;
    on = value;
    _cr_win32_native_redraw(self);
}

- (void)click {
    _CRWin32Segmented *parentControl = group;
    if (!parentControl) return;
    /* a click leaves the focus where it is, but in a control which has it, it goes along */
    _CRWin32Window *w = _cr_win32_view_window(self);
    if (w && w->focus != self && w->focus && w->focus->parent == parentControl) _cr_win32_window_set_focus(w, self);
    [self setOn:parentControl->selectOne ? YES : !on];
    if (parentControl->control) [(__bridge NSSegmentedControl *)parentControl->control _segmentClicked:index];
}

- (NSArray<_CRWin32Control *> *)groupByPlace {
    return [group groupByPlace];
}
- (BOOL)isChosen { return on; }
- (void)choose { [self click]; }
- (BOOL)nativeKey:(WPARAM)key {
    if (key != VK_LEFT && key != VK_RIGHT) return [super nativeKey:key];
    return _cr_win32_group_key(self, key == VK_RIGHT, NO, group && group->selectOne);
}

- (CGFloat)naturalWidth {
    if (wanted > 0) return wanted;
    CGFloat w = image ? _cr_image_points(image, 16).width : _cr_win32_native_text_size(self, label ?: @"").width;
    return ceil(w) + 24;
}

/* As macOS draws a rounded segmented control (measured: 24 pt high, a fill of the text colour at 8 %, no frame, the
   outer corners 6 pt, separators 1 pt wide at 22 % which stop 5 pt short of the top and the bottom): the first segment
   rounds its left corners, the last its right ones; a segment which is on has the accent colour */
- (void)paintRoundedFace:(CGContextRef)c width:(CGFloat)w height:(CGFloat)h state:(UINT)state {
    const CRTheme *theme = _crb_theme();
    NSUInteger count = group ? group->children.count : 1;
    BOOL first = index == 0, last = (NSUInteger)index + 1 >= count;
    CGFloat radius = _CRWin32SegmentRadius;
    CGRect face = CGRectMake(0, 0, w, h);
    /* the corners: a rounded rectangle which reaches beyond the segment where it has no round corner */
    CGRect shape = face;
    if (!first) shape.origin.x -= radius, shape.size.width += radius;
    if (!last) shape.size.width += radius;
    CGContextSaveGState(c);
    CGContextClipToRect(c, face);
    _cr_rounded_path(c, shape, radius);
    if (on) _cr_set_colour(c, theme->accentBackground, 1.0);
    else _cr_set_colour(c, theme->windowForeground, _CRWin32SegmentFill);
    CGContextFillPath(c);
    if ((state & ODS_SELECTED) || (hovered && enabled)) {
        _cr_rounded_path(c, shape, radius);
        _cr_set_colour(c, theme->windowForeground, (state & ODS_SELECTED) ? kPressedShade : kHoverShade);
        CGContextFillPath(c);
    }
    CGContextRestoreGState(c);
    if (!first && !on) {
        _cr_set_colour(c, theme->windowForeground, _CRWin32SeparatorAlpha);
        CGContextFillRect(c, CGRectMake(0, 5, 1, h - 10));
    }
    CRThemeRGB ink = on ? theme->accentForeground : theme->windowForeground;
    if (image) {
        NSSize picture = _cr_image_points(image, 16);
        CGRect at = CGRectMake(floor((w - picture.width) / 2), floor((h - picture.height) / 2), picture.width, picture.height);
        _cr_draw_image(c, image, at);
    } else if (label.length) {
        _cr_draw_title(self, c, label, CGRectMake(0, 0, w, h), ink);
    }
    if ((state & ODS_FOCUS) && !(state & ODS_NOFOCUSRECT)) {
        _cr_rounded_path(c, CGRectInset(face, 2.5, 2.5), radius - 2);
        _cr_set_colour(c, on ? theme->accentForeground : theme->accentBackground, 1.0);
        CGContextSetLineWidth(c, 1);
        CGContextStrokePath(c);
    }
}

- (void)paintFace:(CGContextRef)c width:(CGFloat)w height:(CGFloat)h state:(UINT)state {
    if (!group || !group->square) {
        [self paintRoundedFace:c width:w height:h state:state];
        return;
    }
    const CRTheme *theme = _crb_theme();
    CGRect face = CGRectMake(0.5, 0.5, w - 1, h - 1);
    _cr_set_colour(c, on ? theme->accentBackground : theme->viewBackground, 1.0);
    CGContextFillRect(c, face);
    if ((state & ODS_SELECTED) || (hovered && enabled)) {
        _cr_set_colour(c, theme->windowForeground, (state & ODS_SELECTED) ? kPressedShade : kHoverShade);
        CGContextFillRect(c, face);
    }
    _cr_set_colour(c, theme->windowForeground, 0.25);
    CGContextSetLineWidth(c, 1);
    CGContextStrokeRect(c, face);
    if (image) {
        NSSize picture = _cr_image_points(image, 16);
        _cr_draw_image(c, image, CGRectMake(floor((w - picture.width) / 2), floor((h - picture.height) / 2),
                                            picture.width, picture.height));
    } else if (label.length) {
        _cr_draw_title(self, c, label, CGRectMake(0, 0, w, h),
                       on ? theme->accentForeground : theme->viewForeground);
    }
    if ((state & ODS_FOCUS) && !(state & ODS_NOFOCUSRECT)) {
        _cr_set_colour(c, on ? theme->accentForeground : theme->accentBackground, 1.0);
        CGContextStrokeRect(c, CGRectInset(face, 2, 2));
    }
}

@end

@implementation _CRWin32Segmented

/* (the segments take the focus, not the control around them) */
- (BOOL)isTabStop {
    return NO;
}
- (NSArray<_CRWin32Control *> *)groupByPlace {
    return (NSArray<_CRWin32Control *> *)(id)children;
}
- (_CRWin32View *)focusTarget {
    return _cr_win32_group_focus_target([self groupByPlace]) ?: self;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    CGFloat total = 0;
    for (_CRWin32Segment *s in children) total += [s naturalWidth];
    *minimum = *natural = vertical ? 24 : (int)ceil(total);
}

/* Each segment as wide as it needs; room to spare is shared by those without a width of their own */
- (void)layoutNativeChildren {
    CGFloat total = 0;
    int automatic = 0;
    for (_CRWin32Segment *s in children) {
        total += [s naturalWidth];
        if (s->wanted <= 0) automatic++;
    }
    CGFloat spare = width > total && automatic ? (width - total) / automatic : 0;
    /* In less room than the titles need the segments without a width of their own get narrower, in proportion, and
       their titles end with an ellipsis (as AppKit's do) */
    CGFloat shrink = 1;
    if (width < total && automatic) {
        CGFloat fixed = 0;
        for (_CRWin32Segment *s in children) if (s->wanted > 0) fixed += s->wanted;
        CGFloat wantedByAutomatic = total - fixed;
        if (wantedByAutomatic > 0) shrink = MAX(width - fixed, automatic * 8.0) / wantedByAutomatic;
        if (shrink > 1) shrink = 1;
    }
    CGFloat at = 0;
    for (_CRWin32Segment *s in children) {
        CGFloat w = s->wanted > 0 ? [s naturalWidth] : [s naturalWidth] * shrink + spare;
        s->x = (int)(at + 0.5);
        s->width = (int)(at + w + 0.5) - s->x;
        s->y = 0;
        s->height = height;
        at += w;
    }
}

@end

static _CRWin32Segmented *_cr_segmented(CRViewPeer peer) {
    return (_CRWin32Segmented *)_cr_win32_view(peer);
}

static _CRWin32Segment *_cr_segment(CRViewPeer peer, NSInteger segment) {
    _CRWin32Segmented *s = _cr_segmented(peer);
    if (segment < 0 || (NSUInteger)segment >= s->children.count) return nil;
    return (_CRWin32Segment *)s->children[(NSUInteger)segment];
}

static void _cr_segment_apply_enabled(_CRWin32Segment *s) {
    s->enabled = s->segmentEnabled && s->group->enabled;
    EnableWindow(s->hwnd, s->enabled);
    _cr_win32_native_redraw(s);
}

CRViewPeer _crb_segmented_create(void) {
    return _cr_retain_peer([[_CRWin32Segmented alloc] init], NULL);
}

void _crb_segmented_set_count(CRViewPeer peer, NSSegmentedControl *control, NSInteger count, BOOL selectOne) {
    _CRWin32Segmented *group = _cr_segmented(peer);
    group->control = (__bridge void *)control;
    group->selectOne = selectOne;
    for (_CRWin32View *old in group->children) {
        [(_CRWin32Segment *)old parkNative];
        old->parent = nil;
    }
    [group->children removeAllObjects];
    for (NSInteger i = 0; i < count; i++) {
        _CRWin32Segment *s = [[_CRWin32Segment alloc] init];
        s->group = group;
        s->index = i;
        s->segmentEnabled = YES;
        s->ownerDrawn = YES;
        s->fontFamily = group->fontFamily;
        s->fontSize = group->fontSize;
        s->fontBold = group->fontBold;
        _cr_win32_native_create(s, L"BUTTON", BS_OWNERDRAW | WS_TABSTOP, 0);
        s->parent = group;
        [group->children addObject:s];
        _cr_segment_apply_enabled(s);
    }
    _cr_win32_control_changed(group);
}

void _crb_segmented_release(CRViewPeer peer, void *control) {
    if (_cr_segmented(peer)->control == control) _cr_segmented(peer)->control = NULL;
}

void _crb_segment_set_label(CRViewPeer peer, NSInteger segment, NSString *label) {
    _CRWin32Segment *s = _cr_segment(peer, segment);
    if (!s) return;
    s->label = [label copy];
    s->image = nil;
    _cr_set_button_text(s->hwnd, label);
    _cr_win32_native_redraw(s);
    _cr_win32_control_changed(s);
}

BOOL _crb_segment_is_on(CRViewPeer peer, NSInteger segment) {
    _CRWin32Segment *s = _cr_segment(peer, segment);
    return s && s->on;
}

void _crb_segment_set_on(CRViewPeer peer, NSInteger segment, BOOL on) {
    [_cr_segment(peer, segment) setOn:on];
}

void _crb_segmented_keep_one(CRViewPeer peer, NSInteger segment) {
    [_cr_segment(peer, segment) setOn:YES];
    _crb_segmented_turn_off_others(peer, segment);
}

void _crb_segmented_turn_off_others(CRViewPeer peer, NSInteger segment) {
    if (!_cr_segment(peer, segment)) return;
    for (_CRWin32View *child in _cr_segmented(peer)->children) {
        _CRWin32Segment *s = (_CRWin32Segment *)child;
        if (s->index != segment) [s setOn:NO];
    }
}

void _crb_segment_set_width(CRViewPeer peer, NSInteger segment, CGFloat width) {
    _CRWin32Segment *s = _cr_segment(peer, segment);
    if (!s) return;
    s->wanted = width > 0 ? width : 0;
    _cr_win32_control_changed(s);
}

void _crb_segment_set_tooltip(CRViewPeer peer, NSInteger segment, NSString *toolTip) {
    _CRWin32Segment *s = _cr_segment(peer, segment);
    if (!s) return;
    if (s->tooltip) DestroyWindow(s->tooltip);
    s->tooltip = NULL;
    if (!toolTip.length) return;
    CR_ACTCTX_SCOPE;
    s->tooltip = CreateWindowExW(WS_EX_TOPMOST, TOOLTIPS_CLASSW, NULL, WS_POPUP | TTS_ALWAYSTIP, 0, 0, 0, 0, NULL,
                                 NULL, GetModuleHandleW(NULL), NULL);
    if (!s->tooltip) return;
    s->tooltipDark = NO;
    _cr_win32_give_dark_look(s->tooltip, &s->tooltipDark);
    WCHAR *text = _cr_win32_wstring(toolTip);
    TTTOOLINFOW tool = { 0 };
    tool.cbSize = TTTOOLINFOW_V2_SIZE;
    tool.uFlags = TTF_IDISHWND | TTF_SUBCLASS;
    tool.hwnd = s->hwnd;
    tool.uId = (UINT_PTR)s->hwnd;
    tool.lpszText = text;
    SendMessageW(s->tooltip, TTM_ADDTOOLW, 0, (LPARAM)&tool); /* the text is copied */
    free(text);
}

BOOL _crb_segment_set_image(CRViewPeer peer, NSInteger segment, NSImage *image, NSString *label) {
    _CRWin32Segment *s = _cr_segment(peer, segment);
    if (!s) return NO;
    s->image = image;
    s->label = [label copy];
    _cr_set_button_text(s->hwnd, label);
    _cr_win32_native_redraw(s);
    _cr_win32_control_changed(s);
    return YES;
}

/* The pictures are drawn each time the segment is */
void _crb_segmented_refresh_images(CRViewPeer peer) {
    for (_CRWin32View *child in _cr_segmented(peer)->children) _cr_win32_native_redraw((_CRWin32Control *)child);
}

/* The segments here already share the width of the control */
void _crb_segmented_set_equal(CRViewPeer peer, BOOL equal) {
    (void)peer;
    (void)equal;
}

void _crb_segmented_set_square(CRViewPeer peer, BOOL square) {
    _CRWin32Segmented *group = _cr_segmented(peer);
    if (group->square == square) return;
    group->square = square;
    for (_CRWin32View *child in group->children) _cr_win32_native_redraw((_CRWin32Control *)child);
}

void _crb_segment_set_enabled(CRViewPeer peer, NSInteger segment, BOOL enabled) {
    _CRWin32Segment *s = _cr_segment(peer, segment);
    if (!s) return;
    s->segmentEnabled = enabled;
    _cr_segment_apply_enabled(s);
}

/* --- Color well: a button showing the colour --- */

@interface _CRWin32ColorWell : _CRWin32ButtonBase {
@public
    double r, g, b, a;
}
@end

@implementation _CRWin32ColorWell

- (void)click {
    if (view) [(__bridge NSColorWell *)view _peerClicked];
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    *minimum = *natural = vertical ? 24 : 44;
}

- (void)paintFace:(CGContextRef)c width:(CGFloat)w height:(CGFloat)h state:(UINT)state {
    const CRTheme *theme = _crb_theme();
    CGRect face = CGRectMake(0.5, 0.5, w - 1, h - 1);
    _cr_rounded_path(c, face, 4);
    _cr_set_colour(c, theme->viewBackground, 1.0);
    CGContextFillPath(c);
    if ((state & ODS_SELECTED) || (hovered && enabled)) {
        _cr_rounded_path(c, face, 4);
        _cr_set_colour(c, theme->windowForeground, (state & ODS_SELECTED) ? kPressedShade : kHoverShade);
        CGContextFillPath(c);
    }
    _cr_rounded_path(c, face, 4);
    _cr_set_colour(c, theme->windowForeground, (state & ODS_SELECTED) ? 0.5 : 0.25);
    CGContextSetLineWidth(c, 1);
    CGContextStrokePath(c);
    CGContextSetRGBFillColor(c, r, g, b, a);
    CGContextFillRect(c, CGRectInset(face, 4, 4));
    if ((state & ODS_FOCUS) && !(state & ODS_NOFOCUSRECT)) {
        _cr_rounded_path(c, CGRectInset(face, 2, 2), 3);
        _cr_set_colour(c, theme->accentBackground, 1.0);
        CGContextStrokePath(c);
    }
}

@end

CRViewPeer _crb_color_well_create(void *well) {
    _CRWin32ColorWell *w = [[_CRWin32ColorWell alloc] init];
    w->a = 1;
    w->ownerDrawn = YES;
    _cr_win32_native_create(w, L"BUTTON", BS_OWNERDRAW | WS_TABSTOP, 0);
    return _cr_retain_peer(w, well);
}

void _crb_color_well_set_color(CRViewPeer peer, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    _CRWin32ColorWell *w = (_CRWin32ColorWell *)_cr_win32_view(peer);
    w->r = red;
    w->g = green;
    w->b = blue;
    w->a = alpha;
    _cr_win32_native_redraw(w);
}

/* --- Progress indicator: a bar is the system's control; the spinner (an arc which turns while it runs) and the ring are
   painted here --- */

#define CR_PROGRESS_STEPS 10000
#define CR_PROGRESS_BAR_HEIGHT 15 /* the usual height of a progress bar on Windows, in points */

@class _CRWin32Progress;
static __unsafe_unretained _CRWin32Progress *g_spinners; /* those with a timer */

@interface _CRWin32Progress : _CRWin32Control {
@public
    CRProgressLook look;
    double fraction;
    BOOL shown, running;
    BOOL marquee; /* the block of the native bar moves */
    UINT_PTR timer;
    int phase;
    __unsafe_unretained _CRWin32Progress *nextRunning;
}
- (void)stopTimer;
@end

/* The timer of a spinner ends when it is not to be seen: the paint which shows it again starts it */
static void CALLBACK _cr_spinner_tick(HWND hwnd, UINT message, UINT_PTR timer, DWORD time) {
    (void)hwnd;
    (void)message;
    (void)time;
    for (_CRWin32Progress *s = g_spinners; s; s = s->nextRunning) {
        if (s->timer != timer) continue;
        _CRWin32Window *w = _cr_win32_view_window(s);
        if (!w || !w->hwnd || !IsWindowVisible(w->hwnd) || IsIconic(w->hwnd) || !_cr_win32_view_shows(s)) {
            [s stopTimer];
            _cr_win32_view_repaint(s); /* (the paint comes when it is to be seen again) */
            return;
        }
        s->phase = (s->phase + 1) % 24;
        _cr_win32_view_repaint(s);
        return;
    }
    KillTimer(NULL, timer);
}

@implementation _CRWin32Progress

- (void)dealloc {
    [self stopTimer];
}

- (void)startTimer {
    if (timer) return;
    timer = SetTimer(NULL, 0, 40, _cr_spinner_tick);
    if (!timer) return;
    nextRunning = g_spinners;
    g_spinners = self;
}

- (void)stopTimer {
    if (!timer) return;
    KillTimer(NULL, timer);
    timer = 0;
    if (g_spinners == self) {
        g_spinners = nextRunning;
    } else {
        for (_CRWin32Progress *s = g_spinners; s; s = s->nextRunning) {
            if (s->nextRunning == self) {
                s->nextRunning = nextRunning;
                break;
            }
        }
    }
    nextRunning = nil;
}

- (BOOL)isBar {
    return look == CRProgressLookBar || look == CRProgressLookBusyBar;
}

- (int)position {
    return look == CRProgressLookBar ? (int)lround(fraction * CR_PROGRESS_STEPS) : 0;
}

/* Whether another fraction is another picture: a long job sets the value far more often than the bar grows by a pixel, and
   the bar paints itself for each position */
- (BOOL)movesTo:(double)part {
    if (part == fraction) return NO;
    if (part <= 0 || part >= 1) return YES;
    double length = 360;
    if (look != CRProgressLookRing) {
        RECT r;
        length = hwnd && GetClientRect(hwnd, &r) ? r.right : 0;
        if (length <= 1) return YES; /* (it has no place yet) */
    }
    return lround(part * length) != lround(fraction * length);
}

/* The block of the native bar moves only while the bar can be seen */
- (void)syncMarquee {
    if (!hwnd) return;
    LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
    BOOL wanted = look == CRProgressLookBusyBar && running && (style & WS_VISIBLE) != 0;
    if (wanted == marquee) return;
    marquee = wanted;
    if (wanted) {
        SetWindowLongPtrW(hwnd, GWL_STYLE, style | PBS_MARQUEE);
        SendMessageW(hwnd, PBM_SETMARQUEE, TRUE, 30);
    } else {
        SendMessageW(hwnd, PBM_SETMARQUEE, FALSE, 0);
        SetWindowLongPtrW(hwnd, GWL_STYLE, style & ~(LONG_PTR)PBS_MARQUEE);
        SendMessageW(hwnd, PBM_SETPOS, (WPARAM)[self position], 0);
    }
    _cr_win32_native_redraw(self);
}

- (void)syncNativeAtScale:(double)scale x:(int)px y:(int)py shown:(BOOL)visibleNow {
    [super syncNativeAtScale:scale x:px y:py shown:visibleNow];
    [self syncMarquee];
}

- (void)parkNative {
    [super parkNative];
    [self syncMarquee];
}

/* In the middle of the frame, which has AppKit's height */
- (RECT)nativeRectForFrame:(RECT)frame scale:(double)scale {
    int tall = (int)(CR_PROGRESS_BAR_HEIGHT * scale + 0.5), room = frame.bottom - frame.top;
    if (room > tall) {
        frame.top += (room - tall) / 2;
        frame.bottom = frame.top + tall;
    }
    return frame;
}

/* The pointer is the window's, as over a view which paints itself */
- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    (void)wparam;
    (void)lparam;
    if (message != WM_NCHITTEST) return NO;
    *result = HTTRANSPARENT;
    return YES;
}

- (BOOL)isTabStop {
    return NO;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    *minimum = *natural = ![self isBar] ? 32 : vertical ? 20 : 0;
}

- (void)paintInContext:(CGContextRef)c {
    if (!shown || [self isBar]) return;
    if (look == CRProgressLookSpinner && running) [self startTimer];
    CGFloat side = width < height ? width : height;
    CGFloat line = side / 10 < 2 ? 2 : side / 10;
    CGFloat radius = side / 2 - line;
    if (radius <= 0) return;
    double start = look == CRProgressLookRing ? -M_PI_2 : phase * M_PI / 12;
    double length = look == CRProgressLookRing ? fraction * 2 * M_PI : M_PI_2;
    CGContextSetLineWidth(c, line);
    CGContextSetLineCap(c, look == CRProgressLookRing ? kCGLineCapButt : kCGLineCapRound);
    _cr_set_colour(c, _crb_theme()->windowForeground, 0.15);
    CGContextBeginPath(c);
    CGContextAddArc(c, width / 2.0, height / 2.0, radius, 0, 2 * M_PI, 0);
    CGContextStrokePath(c);
    if (length <= 0) return;
    _cr_set_colour(c, _crb_theme()->accentBackground, 1.0);
    CGContextBeginPath(c);
    CGContextAddArc(c, width / 2.0, height / 2.0, radius, start, start + length, 0);
    CGContextStrokePath(c);
}

@end

CRViewPeer _crb_progress_create(void) {
    _CRWin32Progress *p = [[_CRWin32Progress alloc] init];
    p->shown = YES;
    _cr_win32_native_create(p, PROGRESS_CLASSW, PBS_SMOOTH, 0);
    SendMessageW(p->hwnd, PBM_SETRANGE32, 0, CR_PROGRESS_STEPS);
    return _cr_retain_peer(p, NULL);
}

void _crb_progress_update(CRViewPeer peer, CRProgressLook look, double fraction, BOOL shown, BOOL running) {
    _CRWin32Progress *p = (_CRWin32Progress *)_cr_win32_view(peer);
    BOOL changed = look != p->look || shown != p->shown || running != p->running;
    BOOL moved = changed || [p movesTo:fraction];
    int before = [p position];
    if (moved) p->fraction = fraction;
    p->look = look;
    p->shown = shown;
    p->running = running;
    p->inert = !shown || ![p isBar];
    if ([p position] != before) SendMessageW(p->hwnd, PBM_SETPOS, (WPARAM)[p position], 0);
    if (changed) {
        if (look != CRProgressLookSpinner || !running) [p stopTimer]; /* (the paint starts it) */
        [p syncMarquee];
        _cr_win32_control_changed(p);
    } else if (moved && look == CRProgressLookRing) {
        _crb_view_invalidate(peer);
    }
}

BOOL _crb_progress_animates(CRViewPeer peer) {
    _CRWin32Progress *p = (_CRWin32Progress *)_cr_win32_view(peer);
    return p->marquee || p->timer != 0;
}

/* --- Box: a separator line --- */

@interface _CRWin32Separator : _CRWin32Control
@end

@implementation _CRWin32Separator

- (BOOL)isTabStop {
    return NO;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)vertical;
    (void)forSize;
    *minimum = *natural = 1;
}

- (void)paintInContext:(CGContextRef)c {
    _cr_set_colour(c, _crb_theme()->windowForeground, 0.18);
    if (width >= height) CGContextFillRect(c, CGRectMake(0, height / 2, width, 1));
    else CGContextFillRect(c, CGRectMake(width / 2, 0, 1, height));
}

@end

CRViewPeer _crb_separator_create(void) {
    return _cr_retain_peer([[_CRWin32Separator alloc] init], NULL);
}

void _crb_box_replace_peer(CRViewPeer oldPeer, CRViewPeer newPeer, NSView *view, CRViewPeer parent, BOOL hidden,
                           int width, int height) {
    _crb_view_adopt(newPeer, (__bridge void *)view);
    _crb_view_set_size_request(newPeer, width > 0 ? width : -1, height > 0 ? height : -1);
    _crb_view_set_visible(newPeer, !hidden);
    _crb_view_remove_from_parent(oldPeer);
    if (parent) _crb_view_add_child(parent, newPeer);
    _crb_view_release(oldPeer, (__bridge void *)view);
}

/* --- Image view --- */

@interface _CRWin32ImageView : _CRWin32Control
@end

@implementation _CRWin32ImageView

- (BOOL)isTabStop {
    return NO;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)vertical;
    (void)forSize;
    *minimum = *natural = 0;
}

- (void)paintInContext:(CGContextRef)c {
    if (view) [(__bridge NSImageView *)view _drawInContext:c width:width height:height];
}

@end

CRViewPeer _crb_image_view_create(NSView *view) {
    return _cr_retain_peer([[_CRWin32ImageView alloc] init], (__bridge void *)view);
}

/* --- Any control --- */

void _crb_control_set_enabled(CRViewPeer peer, BOOL enabled) {
    _CRWin32Control *c = _cr_control(peer);
    if (!c) return;
    c->enabled = enabled;
    if (!enabled) {
        /* a disabled window keeps the keyboard, which then goes nowhere */
        _CRWin32Window *w = _cr_win32_view_window(c);
        if (w && w->focus && _crb_view_contains(peer, (__bridge CRViewPeer)w->focus)) {
            _cr_win32_window_set_focus(w, nil);
        }
    }
    if (c->hwnd) EnableWindow(c->hwnd, enabled);
    for (_CRWin32View *child in c->children) {
        if ([child isKindOfClass:[_CRWin32Segment class]]) _cr_segment_apply_enabled((_CRWin32Segment *)child);
    }
    _cr_win32_native_redraw(c);
    _crb_view_invalidate(peer);
}

static void _cr_apply_font(_CRWin32Control *c, NSFont *font) {
    NSString *family = font.fontName;
    c->fontFamily = family.length && ![family isEqualToString:_crb_system_font_family()] ? [family copy] : nil;
    c->fontSize = font && font.pointSize > 0 ? font.pointSize : 13.0;
    c->fontBold = font.isBold;
    c->fontScale = 0; /* the font of the native control is made anew */
    _cr_win32_native_apply_font(c, _cr_win32_peer_scale(c));
    for (_CRWin32View *child in c->children) {
        if ([child isKindOfClass:[_CRWin32Control class]]) _cr_apply_font((_CRWin32Control *)child, font);
    }
}

void _crb_control_set_font(CRViewPeer peer, NSFont *font) {
    if (!peer) return;
    _CRWin32Control *c = _cr_control(peer);
    if (!c) return;
    _cr_apply_font(c, font);
    _cr_win32_control_changed(c);
}

#endif /* _WIN32 */
