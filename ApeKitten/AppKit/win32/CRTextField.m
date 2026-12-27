/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Text fields on Windows (backend/_crb_control.h). A label paints its text itself (GDI+), wrapped at the words when
 * asked to. An entry or a search field is an EDIT; one which looks and behaves like text (inert) paints itself as a
 * label does. The Edit menu's actions work on the EDIT. A field which is the cell of a table is inert until it is
 * edited. A combo box is a COMBOBOX with an edit of its own.
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../_CRModernMenu.h"
#import "../_CRTables.h"
#import "../backend/_crb_theme.h"
#import "../backend/_crb_text.h"
#import "../../Foundation/_CRLocalization.h"
#import <objc/runtime.h>
#include <math.h>
#include <string.h>

#define CR_SEARCH_TIMER 0x4352
#define CR_SEARCH_DELAY 150 /* ms, as a GtkSearchEntry waits */
#define CR_ENTRY_WIDTH 150
/* A search field as macOS draws it (measured with NSSearchField): corners 7 pt, the magnifier in the first 24 pt,
   the clear button in the last 24 */
#define CR_SEARCH_RADIUS 7.0
#define CR_SEARCH_LEFT 24
#define CR_SEARCH_RIGHT 24
/* As on macOS, a label's text is this far inside its frame */
#define CR_LABEL_PADDING 2

int _crb_label_padding(void) {
    return CR_LABEL_PADDING;
}

/* --- Painted text --- */

@interface _CRWin32Label : _CRWin32Control {
@public
    NSString *text;
    NSTextAlignment alignment;
    BOOL wraps;
    NSUInteger lineBreakMode; /* what happens to a line which does not fit (NSLineBreakMode; clipping as in AppKit) */
}
@end

@implementation _CRWin32Label

- (NSSize)sizeOfText:(NSString *)string context:(CGContextRef)c {
    CRTextLayoutRef layout = _crb_text_create(c, string, _cr_win32_font_family(self), fontSize, fontBold,
                                              CRTextAlignmentLeft, 0);
    NSSize size = _crb_text_size(layout);
    _crb_text_release(layout);
    return size;
}

/* The text with its lines broken where they would be wider than `room`; a word wider than that stays whole */
- (NSString *)textWrappedTo:(CGFloat)room {
    if (!wraps || room <= 0) return text ?: @"";
    NSMutableString *out = [NSMutableString string];
    NSArray<NSString *> *paragraphs = [text ?: @"" componentsSeparatedByString:@"\n"];
    for (NSUInteger p = 0; p < paragraphs.count; p++) {
        if (p) [out appendString:@"\n"];
        NSString *line = nil;
        for (NSString *word in [paragraphs[p] componentsSeparatedByString:@" "]) {
            NSString *longer = line ? [NSString stringWithFormat:@"%@ %@", line, word] : word;
            if (line.length && [self sizeOfText:longer context:NULL].width > room) {
                [out appendString:line];
                [out appendString:@"\n"];
                line = word;
            } else {
                line = longer;
            }
        }
        if (line) [out appendString:line];
    }
    return out;
}

- (BOOL)heightDependsOnWidth {
    return wraps;
}

- (BOOL)isTabStop {
    return NO;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    int padding = 2 * CR_LABEL_PADDING;
    if (vertical) {
        NSSize size = [self sizeOfText:[self textWrappedTo:forSize - padding] context:NULL];
        if (size.height <= 0) size.height = [self sizeOfText:@" " context:NULL].height;
        *minimum = *natural = (int)ceil(size.height);
        return;
    }
    NSSize size = [self sizeOfText:text ?: @"" context:NULL];
    *minimum = *natural = (int)ceil(size.width) + padding;
    if (!wraps) {
        /* a line which ends with an ellipsis where the room does needs room only for that */
        if (lineBreakMode == NSLineBreakByTruncatingHead || lineBreakMode == NSLineBreakByTruncatingTail ||
            lineBreakMode == NSLineBreakByTruncatingMiddle) {
            int dots = (int)ceil([self sizeOfText:@"\u2026" context:NULL].width) + padding;
            if (dots < *minimum) *minimum = dots;
        }
        return;
    }
    CGFloat widest = 0;
    for (NSString *word in [text componentsSeparatedByString:@" "]) {
        CGFloat w = [self sizeOfText:word context:NULL].width;
        if (w > widest) widest = w;
    }
    if ((int)ceil(widest) + padding < *minimum) *minimum = (int)ceil(widest) + padding;
}

- (int)baselineForNaturalHeight:(int)natural {
    double line, ascent;
    _cr_win32_font_metrics(self, &line, &ascent);
    int lines = 1;
    for (NSUInteger i = 0; i < text.length; i++) lines += [text characterAtIndex:i] == '\n';
    CGFloat above = (natural - lines * line) / 2;
    return (int)((above > 0 ? above : 0) + ascent + 0.5);
}

/* How much of the selection's text colour a semantic label colour keeps on an emphasized row (nil: a label's);
   0: not one of them, the colour stays */
static CGFloat _cr_label_strength(NSColor *color) {
    if (!color || color == NSColor.labelColor) return 1.0;
    if (color == NSColor.secondaryLabelColor) return 0.85;
    if (color == NSColor.tertiaryLabelColor) return 0.65;
    if (color == NSColor.quaternaryLabelColor) return 0.5;
    return 0;
}

BOOL _cr_win32_text_color(_CRWin32Control *peer, BOOL emphasized, CGFloat rgba[4]) {
    NSView *field = _cr_win32_view_nsview(peer);
    NSColor *color = [field isKindOfClass:[NSTextField class]] ? [(NSTextField *)field _explicitTextColor] : nil;
    if ([field isKindOfClass:[NSTextField class]] && [(NSTextField *)field _onEmphasizedBackground]) emphasized = YES;
    CGFloat strength = emphasized ? _cr_label_strength(color) : 0;
    if (strength > 0) {
        CRThemeRGB selected = _crb_theme()->accentForeground;
        rgba[0] = selected.r, rgba[1] = selected.g, rgba[2] = selected.b, rgba[3] = strength;
    } else if (color) {
        [color getRed:&rgba[0] green:&rgba[1] blue:&rgba[2] alpha:&rgba[3]];
    } else {
        return NO;
    }
    return YES;
}

/* The text colour of the native EDIT of a field (nil from here: the theme's text colour). The EDIT is always drawn
   on the colour of the theme's entries, whatever row a cell's field is in, so the emphasized colour of a selected row
   (white) never applies to it: it would be white on white once the selection inside the edit is collapsed. */
BOOL _cr_win32_edit_text_color(_CRWin32Control *peer, CGFloat rgba[4]) {
    NSView *field = _cr_win32_view_nsview(peer);
    NSColor *color = [field isKindOfClass:[NSTextField class]] ? [(NSTextField *)field _explicitTextColor] : nil;
    if (!color) return NO;
    [color getRed:&rgba[0] green:&rgba[1] blue:&rgba[2] alpha:&rgba[3]];
    return YES;
}

static void _cr_paint_text(_CRWin32Control *peer, CGContextRef c, NSString *string, NSTextAlignment alignment,
                           CGFloat width, CGFloat height) {
    if (!string.length) return;
    CRTextAlignment a = alignment == NSTextAlignmentCenter ? CRTextAlignmentCenter
                        : alignment == NSTextAlignmentRight ? CRTextAlignmentRight : CRTextAlignmentLeft;
    /* AppKit draws the section title of a source list in a style of its own, whatever the field's font is */
    BOOL heading = [peer onSourceListHeading];
    CRTextLayoutRef layout = _crb_text_create(c, string, _cr_win32_font_family(peer), heading ? 11 : peer->fontSize,
                                              heading ? YES : peer->fontBold, a, width);
    NSSize size = _crb_text_size(layout);
    CRThemeRGB fg = _crb_theme()->windowForeground;
    CGFloat rgba[4] = { fg.r, fg.g, fg.b, 1.0 };
    _cr_win32_text_color(peer, [peer onEmphasizedSelection], rgba);
    if (heading) rgba[3] *= 0.6;
    if (!peer->enabled) rgba[3] *= 0.45;
    CGContextSaveGState(c);
    CGFloat above = floor((height - size.height) / 2);
    CGContextTranslateCTM(c, 0, above > 0 ? above : 0);
    _crb_text_draw(layout, c, rgba);
    CGContextRestoreGState(c);
    _crb_text_release(layout);
}

/* The text of a line which is wider than `room`, with the beginning (mode head) or the middle (mode middle) of it left out
   for an ellipsis: the most of the text which fits */
- (NSString *)textTruncatedTo:(CGFloat)room mode:(NSUInteger)mode {
    NSString *string = text ?: @"";
    NSUInteger count = string.length;
    NSUInteger low = 0, high = count; /* characters kept: `low` fits */
    NSString * (^with)(NSUInteger) = ^NSString *(NSUInteger kept) {
        if (mode == NSLineBreakByTruncatingHead) {
            if (!kept) return @"\u2026";
            NSUInteger start = [string rangeOfComposedCharacterSequenceAtIndex:count - kept].location;
            return [@"\u2026" stringByAppendingString:[string substringFromIndex:start]];
        }
        NSUInteger front = (kept + 1) / 2, back = kept - front;
        NSUInteger frontEnd = front ? NSMaxRange([string rangeOfComposedCharacterSequenceAtIndex:front - 1]) : 0;
        NSUInteger backStart = back ? [string rangeOfComposedCharacterSequenceAtIndex:count - back].location : count;
        return [NSString stringWithFormat:@"%@\u2026%@", [string substringToIndex:frontEnd],
                                          [string substringFromIndex:backStart]];
    };
    while (low < high) {
        NSUInteger middle = (low + high + 1) / 2;
        if ([self sizeOfText:with(middle) context:NULL].width <= room) low = middle;
        else high = middle - 1;
    }
    return with(low);
}

- (void)paintInContext:(CGContextRef)c {
    int room = width - 2 * CR_LABEL_PADDING;
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, CR_LABEL_PADDING, 0);
    NSString *shown = [self textWrappedTo:room];
    CGFloat limit = room;
    /* a line which does not fit: an ellipsis (GDI+ puts it at the tail), or it is cut at the edge as AppKit's label does */
    if (!wraps && room > 0 && [self sizeOfText:shown context:NULL].width > room) {
        BOOL oneLine = [shown rangeOfString:@"\n"].location == NSNotFound;
        if (lineBreakMode == NSLineBreakByTruncatingHead || lineBreakMode == NSLineBreakByTruncatingMiddle) {
            if (oneLine) shown = [self textTruncatedTo:room mode:lineBreakMode];
        } else if (lineBreakMode != NSLineBreakByTruncatingTail) {
            CGContextClipToRect(c, CGRectMake(0, 0, room, height));
            limit = 0;
        }
    }
    _cr_paint_text(self, c, shown, alignment, limit, height);
    CGContextRestoreGState(c);
}

@end

/* --- Entries --- */

@interface _CRWin32Entry : _CRWin32Control {
@public
    BOOL search, plain, editable, released;
    BOOL windowLeft; /* the keyboard went to another window: editing goes on, as in AppKit */
    CRFieldWidth widthMode;
    NSTextAlignment alignment;
    NSString *placeholder;
    NSString *text; /* what the control holds, to tell what changes it */
    HWND edit;      /* the EDIT: the control itself, or a part of a combo box */
}
@end

@implementation _CRWin32Entry

- (instancetype)init {
    self = [super init];
    if (self) {
        editable = YES;
        editsText = YES;
        text = @"";
    }
    return self;
}

/* The field, unless it is going away */
- (id)field {
    return view && !released ? (__bridge id)view : nil;
}

- (void)command:(unsigned)code {
    if (code != EN_CHANGE) return;
    NSString *now = _cr_win32_window_text(hwnd);
    if ([now isEqualToString:text]) return;
    if (placeholder.length && !now.length != !text.length) InvalidateRect(edit, NULL, TRUE);
    text = now;
    if (inert) _cr_win32_control_changed(self);
    if (search) {
        [self redrawFrame]; /* (the clear button comes and goes with the text) */
        SetTimer(hwnd, CR_SEARCH_TIMER, CR_SEARCH_DELAY, NULL);
        [(NSSearchField *)[self field] _searchTextChanged];
    } else {
        [(NSTextField *)[self field] _textChangedByUser];
    }
}

- (void)focusChanged:(BOOL)focused {
    NSTextField *field = [self field];
    [self redrawFrame];
    if (focused) [field _peerFocused];
    else if (!windowLeft) [field _peerUnfocused];
}

- (void)focusedByProgram {
    if (!inert) SendMessageW(edit, EM_SETSEL, 0, -1);
}

/* The placeholder of an empty field, with the focus too. (The EDIT's own, its cue banner, has the system's grey, whatever
   the theme is.) */
- (void)nativePart:(HWND)part paintedInto:(HDC)dc {
    if (part != edit || !placeholder.length || GetWindowTextLengthW(edit) > 0) return;
    WCHAR *wide = _cr_win32_wstring(placeholder);
    if (!wide) return;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [NSColor.placeholderTextColor getRed:&r green:&g blue:&b alpha:&a];
    RECT line = { 0 };
    SendMessageW(edit, EM_GETRECT, 0, (LPARAM)&line);
    HGDIOBJ old = SelectObject(dc, font ? (HGDIOBJ)font : GetStockObject(DEFAULT_GUI_FONT));
    COLORREF oldColour = SetTextColor(dc, RGB((int)(r * 255), (int)(g * 255), (int)(b * 255)));
    int oldMode = SetBkMode(dc, TRANSPARENT);
    UINT place = alignment == NSTextAlignmentCenter ? DT_CENTER : alignment == NSTextAlignmentRight ? DT_RIGHT : DT_LEFT;
    DrawTextW(dc, wide, -1, &line, DT_SINGLELINE | DT_NOPREFIX | DT_TOP | place);
    SetBkMode(dc, oldMode);
    SetTextColor(dc, oldColour);
    SelectObject(dc, old);
    free(wide);
}

/* The height of a line of the EDIT's font, in pixels */
- (int)linePixels {
    HDC dc = GetDC(hwnd);
    HGDIOBJ old = SelectObject(dc, font ? (HGDIOBJ)font : GetStockObject(DEFAULT_GUI_FONT));
    TEXTMETRICW metrics = { 0 };
    GetTextMetricsW(dc, &metrics);
    SelectObject(dc, old);
    ReleaseDC(hwnd, dc);
    return metrics.tmHeight;
}

/* An EDIT draws its line at the top of its client area: inside a bezel that area is a line in the middle, and what is
   above and below it is painted here */
- (void)paintAroundLine {
    RECT outer, client;
    GetWindowRect(hwnd, &outer);
    GetClientRect(hwnd, &client);
    MapWindowPoints(hwnd, NULL, (POINT *)&client, 2);
    OffsetRect(&client, -outer.left, -outer.top);
    OffsetRect(&outer, -outer.left, -outer.top);
    int edge = client.left < 2 ? client.left : 2;
    CRThemeRGB bg = _crb_theme()->viewBackground;
    HDC dc = GetWindowDC(hwnd);
    SetDCBrushColor(dc, RGB((int)(bg.r * 255), (int)(bg.g * 255), (int)(bg.b * 255)));
    HBRUSH brush = (HBRUSH)GetStockObject(DC_BRUSH);
    RECT above = { edge, edge, outer.right - edge, client.top };
    RECT below = { edge, client.bottom, outer.right - edge, outer.bottom - edge };
    if (above.bottom > above.top) FillRect(dc, &above, brush);
    if (below.bottom > below.top) FillRect(dc, &below, brush);
    ReleaseDC(hwnd, dc);
}

- (void)fontChanged {
    SetWindowPos(hwnd, NULL, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

/* --- The frame of a search field ---
   As macOS draws NSSearchField: a rounded rectangle filled with the field's background, a hairline, a magnifier at
   the left and, while there is text, a round clear button at the right. The EDIT sits between them; the frame is its
   non-client area, painted over what is behind the field. */

- (double)searchScale {
    return fontScale > 0 ? fontScale : 1.0;
}

- (BOOL)hasSearchText {
    return GetWindowTextLengthW(hwnd) > 0;
}

- (void)paintSearchFrame:(CGContextRef)c width:(CGFloat)w height:(CGFloat)h focused:(BOOL)focused {
    const CRTheme *theme = _crb_theme();
    CRThemeRGB fg = theme->windowForeground;
    CGFloat radius = CR_SEARCH_RADIUS < h / 2 ? CR_SEARCH_RADIUS : h / 2;
    CGRect face = CGRectMake(0.5, 0.5, w - 1, h - 1);
    CGFloat x0 = face.origin.x, y0 = face.origin.y, x1 = x0 + face.size.width, y1 = y0 + face.size.height;
#define SEARCH_PATH() \
    CGContextBeginPath(c); \
    CGContextMoveToPoint(c, x0 + radius, y0); \
    CGContextAddArc(c, x1 - radius, y0 + radius, radius, -M_PI_2, 0, 0); \
    CGContextAddArc(c, x1 - radius, y1 - radius, radius, 0, M_PI_2, 0); \
    CGContextAddArc(c, x0 + radius, y1 - radius, radius, M_PI_2, M_PI, 0); \
    CGContextAddArc(c, x0 + radius, y0 + radius, radius, M_PI, 3 * M_PI_2, 0); \
    CGContextClosePath(c)
    CRThemeRGB bg = theme->viewBackground;
    SEARCH_PATH();
    CGContextSetRGBFillColor(c, bg.r, bg.g, bg.b, 1.0);
    CGContextFillPath(c);
    SEARCH_PATH();
    if (focused) {
        CRThemeRGB accent = theme->accentBackground;
        CGContextSetRGBStrokeColor(c, accent.r, accent.g, accent.b, 1.0);
    } else {
        CGContextSetRGBStrokeColor(c, fg.r, fg.g, fg.b, 0.25);
    }
    CGContextSetLineWidth(c, 1);
    CGContextStrokePath(c);
#undef SEARCH_PATH
    /* the magnifier: a ring and a handle, in the secondary label colour */
    CGFloat midY = h / 2;
    CGContextSetRGBStrokeColor(c, fg.r, fg.g, fg.b, 0.5);
    CGContextSetLineWidth(c, 1.4);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextBeginPath(c);
    CGContextAddArc(c, 12.5, midY - 1, 4.2, 0, 2 * M_PI, 0);
    CGContextStrokePath(c);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 15.7, midY + 2.2);
    CGContextAddLineToPoint(c, 19, midY + 5.5);
    CGContextStrokePath(c);
    if ([self hasSearchText]) {
        /* the clear button: a grey disc with a cross */
        CGFloat cx = w - CR_SEARCH_RIGHT / 2.0 - 1;
        CGContextBeginPath(c);
        CGContextAddArc(c, cx, midY, 7, 0, 2 * M_PI, 0);
        CGContextSetRGBFillColor(c, fg.r, fg.g, fg.b, 0.45);
        CGContextFillPath(c);
        CGContextSetRGBStrokeColor(c, bg.r, bg.g, bg.b, 1.0);
        CGContextSetLineWidth(c, 1.4);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, cx - 2.4, midY - 2.4);
        CGContextAddLineToPoint(c, cx + 2.4, midY + 2.4);
        CGContextMoveToPoint(c, cx + 2.4, midY - 2.4);
        CGContextAddLineToPoint(c, cx - 2.4, midY + 2.4);
        CGContextStrokePath(c);
    }
}

- (void)paintSearchNonClient {
    RECT outer, client;
    GetWindowRect(hwnd, &outer);
    GetClientRect(hwnd, &client);
    MapWindowPoints(hwnd, NULL, (POINT *)&client, 2);
    OffsetRect(&client, -outer.left, -outer.top);
    int w = outer.right - outer.left, h = outer.bottom - outer.top;
    HDC dc = GetWindowDC(hwnd);
    ExcludeClipRect(dc, client.left, client.top, client.right, client.bottom);
    BOOL focused = GetFocus() == hwnd;
    [self paintWindowRectInto:dc at:0 y:0 width:w height:h disabled:NO
                        paint:^(CGContextRef c, CGFloat pw, CGFloat ph) {
                            [self paintSearchFrame:c width:pw height:ph focused:focused];
                        }];
    ReleaseDC(hwnd, dc);
}

/* The clear button's place, as a point in the field's window in pixels */
- (BOOL)searchClearAt:(POINT)clientPoint {
    if (!search || [self hasSearchText] == NO) return NO;
    POINT p = clientPoint;
    ClientToScreen(hwnd, &p);
    RECT outer;
    GetWindowRect(hwnd, &outer);
    return p.x - outer.left >= (outer.right - outer.left) - (int)(CR_SEARCH_RIGHT * [self searchScale]);
}

/* (the frame of the system does not show the focus, those which are painted here do) */
- (void)redrawFrame {
    if ((search || dark) && !plain) RedrawWindow(hwnd, NULL, NULL, RDW_FRAME | RDW_INVALIDATE);
}

- (BOOL)nativeKey:(WPARAM)key {
    if (key == 'A' && GetKeyState(VK_CONTROL) < 0 && GetKeyState(VK_MENU) >= 0) {
        SendMessageW(edit, EM_SETSEL, 0, -1); /* not every EDIT does it */
        return YES;
    }
    if (key != VK_RETURN) return NO;
    NSTextField *field = [self field];
    if (search) {
        KillTimer(hwnd, CR_SEARCH_TIMER);
        [(NSSearchField *)field _searchReturnPressed];
    } else {
        if ([field _delegateDoesCommand:@selector(insertNewline:)]) return YES;
        if (![field _endEditingByReturn]) return YES; /* the delegate keeps the edit going */
        [field _sendFieldAction];
        [field _returnPressed];
    }
    return YES;
}

/* Return, Escape and Tab in the field of a cell of a table belong to the cell, not to the window's buttons */
- (BOOL)keyBeforeWindow:(WPARAM)key {
    if (key == VK_TAB && search) {
        if (GetKeyState(VK_CONTROL) < 0 || GetKeyState(VK_MENU) < 0) return NO;
        return [[self field] _plainFieldTab:GetKeyState(VK_SHIFT) < 0 ? 2 : 1];
    }
    if (search || (key != VK_ESCAPE && key != VK_TAB && key != VK_RETURN)) return NO;
    /* (a field with an action of its own has Return before the default button of the window, as in AppKit) */
    if (key == VK_RETURN) {
        NSTextField *field = [self field];
        return ([field _cellTable] != nil || field.action != NULL) && [self nativeKey:key];
    }
    if (GetKeyState(VK_CONTROL) < 0 || GetKeyState(VK_MENU) < 0) return NO;
    NSInteger kind = key == VK_ESCAPE ? 0 : GetKeyState(VK_SHIFT) < 0 ? 2 : 1;
    /* The cell editor of a table without views does not take Escape (measured on a Mac): the window offers it to the
       delegate and presses its Cancel button, the table gives the edit up only when nobody else has the key */
    if (kind == 0 && [[[self field] _cellTable] _cellBased]) return NO;
    return [[self field] _tableCellKey:kind];
}

- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    *result = 0;
    /* what an EDIT of one line has no use for: it would beep. Control+Z (and Y) are the window's undo and redo, not
       the EDIT's own undo of its last change (NSTextField.m) */
    if (message == WM_CHAR && (wparam == '\r' || wparam == '\n' || wparam == 0x1b || wparam == '\t' || wparam == 1 ||
                               wparam == 0x1a || wparam == 0x19)) {
        return YES;
    }
    /* (the EDIT's context menu: Undo) */
    if ((message == WM_UNDO || message == EM_UNDO) && [self field]) {
        [NSApp sendAction:@selector(undo:) to:nil from:[self field]];
        *result = TRUE;
        return YES;
    }
    if (message == WM_CONTEXTMENU && [self field] && _cr_win32_show_text_menu(self, edit, lparam)) return YES;
    if (message == WM_TIMER && wparam == CR_SEARCH_TIMER) {
        KillTimer(hwnd, CR_SEARCH_TIMER);
        [(NSSearchField *)[self field] _searchDelayElapsed];
        return YES;
    }
    if (message == WM_KILLFOCUS) {
        /* not for a popover, which closes then */
        HWND to = (HWND)wparam, root = GetAncestor(hwnd, GA_ROOT);
        _CRWin32Window *w = _cr_win32_view_window(self);
        windowLeft = w && w->focus == self && w->nsWindow &&
                     !_cr_win32_is_popover_window((__bridge NSWindow *)w->nsWindow) &&
                     (!to || GetAncestor(to, GA_ROOT) != root);
        return NO;
    }
    if (plain) return NO;
    if (search && !released) {
        if ((message == WM_LBUTTONDOWN || message == WM_LBUTTONDBLCLK) &&
            [self searchClearAt:(POINT){ (short)LOWORD(lparam), (short)HIWORD(lparam) }]) {
            SetFocus(hwnd);
            SetWindowTextW(hwnd, L""); /* EN_CHANGE: the search goes on with nothing */
            return YES;
        }
        if (message == WM_SETCURSOR && LOWORD(lparam) == HTCLIENT) {
            POINT p;
            GetCursorPos(&p);
            ScreenToClient(hwnd, &p);
            if ([self searchClearAt:p]) {
                SetCursor(LoadCursorW(NULL, IDC_ARROW));
                *result = TRUE;
                return YES;
            }
        }
        if (message == WM_NCPAINT) {
            [self paintSearchNonClient];
            return YES;
        }
    }
    if (message == WM_NCCALCSIZE && search && !released) {
        *result = DefSubclassProc(hwnd, message, wparam, lparam);
        RECT *r = (RECT *)lparam;
        double s = [self searchScale];
        r->left += (int)(CR_SEARCH_LEFT * s + 0.5);
        r->right -= (int)(CR_SEARCH_RIGHT * s + 0.5);
        int line = [self linePixels], slack = r->bottom - r->top - line;
        if (slack > 0) {
            r->top += slack / 2;
            r->bottom = r->top + line;
        }
        return YES;
    }
    if (message == WM_NCCALCSIZE) {
        *result = DefSubclassProc(hwnd, message, wparam, lparam);
        RECT *r = (RECT *)lparam; /* (the first of NCCALCSIZE_PARAMS' rects too) */
        int line = [self linePixels], slack = r->bottom - r->top - line;
        if (slack > 0) {
            r->top += slack / 2;
            r->bottom = r->top + line;
        }
        return YES;
    }
    if (message == WM_NCPAINT && dark) {
        _cr_win32_dark_field_frame(self, GetFocus() == hwnd);
        return YES;
    }
    if (message == WM_NCPAINT) {
        *result = DefSubclassProc(hwnd, message, wparam, lparam);
        [self paintAroundLine];
        return YES;
    }
    if (message == WM_NCHITTEST) {
        /* all of the field takes the pointer */
        POINT p = { (short)LOWORD(lparam), (short)HIWORD(lparam) };
        RECT outer;
        GetWindowRect(hwnd, &outer);
        *result = DefSubclassProc(hwnd, message, wparam, lparam);
        if (PtInRect(&outer, p)) *result = HTCLIENT;
        return YES;
    }
    return NO;
}

- (BOOL)isStaticText {
    return plain && !editable;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    if (vertical) {
        double line, ascent;
        _cr_win32_font_metrics(self, &line, &ascent);
        int h = (int)ceil(line);
        if (!plain) {
            /* as AppKit's: a line of its system font (16 at 13 points) and 4 above and below; never less than this
               font's line and the edges need */
            int asMac = (int)(fontSize * 16 / 13 + 0.5) + 8;
            h = h + 4 > asMac ? h + 4 : asMac;
        }
        *minimum = *natural = h;
        return;
    }
    switch (widthMode) {
        case CRFieldWidthAsAsked:
            *minimum = *natural = 0;
            break;
        case CRFieldWidthShrinkable:
            *minimum = 40;
            *natural = CR_ENTRY_WIDTH;
            break;
        default:
            *minimum = *natural = CR_ENTRY_WIDTH;
    }
}

- (int)baselineForNaturalHeight:(int)natural {
    double line, ascent;
    _cr_win32_font_metrics(self, &line, &ascent);
    return (int)((natural - line) / 2 + ascent + 0.5);
}

/* Without a bezel there is no frame which would center the line */
- (RECT)nativeRectForFrame:(RECT)frame scale:(double)scale {
    if (!plain) return frame;
    double line, ascent;
    _cr_win32_font_metrics(self, &line, &ascent);
    int h = (int)(line * scale + 0.5);
    if (frame.bottom - frame.top > h) {
        frame.top += (frame.bottom - frame.top - h) / 2;
        frame.bottom = frame.top + h;
    }
    return frame;
}

- (void)paintInContext:(CGContextRef)c {
    if (!inert) return;
    int padding = [self isStaticText] ? CR_LABEL_PADDING : 0;
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, padding, 0);
    _cr_paint_text(self, c, text, alignment, width - 2 * padding, height);
    CGContextRestoreGState(c);
}

@end

static _CRWin32Label *_cr_label(CRViewPeer peer) {
    return (_CRWin32Label *)_cr_win32_view(peer);
}

static _CRWin32Entry *_cr_entry(CRViewPeer peer) {
    _CRWin32View *v = peer ? _cr_win32_view(peer) : nil;
    return [v isKindOfClass:[_CRWin32Entry class]] ? (_CRWin32Entry *)v : nil;
}

CRViewPeer _crb_label_create(void) {
    _CRWin32Label *label = [[_CRWin32Label alloc] init];
    label->text = @"";
    label->lineBreakMode = NSLineBreakByClipping;
    return (CRViewPeer)CFBridgingRetain(label);
}

static _CRWin32Entry *_cr_new_entry(void *field, BOOL search) {
    _CRWin32Entry *e = [[_CRWin32Entry alloc] init];
    e->view = field;
    e->search = search;
    /* (a search field has the frame it paints itself, no client edge) */
    _cr_win32_native_create(e, L"EDIT", ES_AUTOHSCROLL | WS_TABSTOP, search ? 0 : WS_EX_CLIENTEDGE);
    e->edit = e->hwnd;
    SendMessageW(e->edit, EM_SETLIMITTEXT, 0, 0);
    return e;
}

/* --- Combo boxes --- */

/* An entry whose native control is a combo box. The list is the system's, or a modern menu where those are in use. Down
   and Up open it, as they do on macOS; Return and Escape are the system's list's own while it is open. */
@interface _CRWin32Combo : _CRWin32Entry {
@public
    BOOL chosen, cancelled; /* what became of the open list */
    NSString *openText;     /* what the field held when the list opened */
}
@end

@implementation _CRWin32Combo

- (void)dealloc {
    if (edit && edit != hwnd) _cr_win32_native_detach(edit);
}

- (NSComboBox *)comboBox {
    return [self field];
}

- (BOOL)dropped {
    return SendMessageW(hwnd, CB_GETDROPPEDSTATE, 0, 0) != 0;
}

/* The height of the closed control, in pixels: that of the selection and the frame */
- (int)closedHeight {
    return (int)SendMessageW(hwnd, CB_GETITEMHEIGHT, (WPARAM)-1, 0) + 6;
}

- (void)command:(unsigned)code {
    NSComboBox *combo = [self comboBox];
    switch (code) {
        case CBN_EDITCHANGE:
            [super command:EN_CHANGE];
            break;
        case CBN_DROPDOWN:
            chosen = cancelled = NO;
            openText = _cr_win32_window_text(hwnd);
            [combo _peerWillPopUp];
            break;
        case CBN_SELENDOK:
            [self choose:SendMessageW(hwnd, CB_GETCURSEL, 0, 0)];
            break;
        case CBN_CLOSEUP: {
            [combo _peerWillDismiss];
            /* the list puts what it highlights into the edit: that goes again unless it was chosen */
            __weak _CRWin32Combo *weakSelf = self;
            _crb_app_perform_when_idle(^{
                [weakSelf restoreText];
            });
            break;
        }
        default:
            break;
    }
}

/* The item was picked: told once the combo box is done with it, as it puts the item's text into the edit */
- (void)choose:(NSInteger)index {
    if (index < 0 || chosen || cancelled) return;
    chosen = YES;
    __weak _CRWin32Combo *weakSelf = self;
    _crb_app_perform_when_idle(^{
        _CRWin32Combo *peer = weakSelf;
        if (!peer) return;
        [[peer comboBox] _peerChoseItemAtIndex:index];
        peer->text = _cr_win32_window_text(peer->hwnd);
    });
}

- (void)restoreText {
    if (chosen || !openText || [self dropped]) return;
    text = openText;
    WCHAR *wide = _cr_win32_wstring(openText);
    SetWindowTextW(hwnd, wide);
    free(wide);
}

- (BOOL)keepsKeyEscape:(BOOL)escape {
    (void)escape;
    return [self dropped];
}

/* The list as a modern menu; NO: the system's is to open. button: the one which is down, 0: a key opens it. This returns
   when the list has closed. */
- (BOOL)showModernList:(unsigned)button {
    NSComboBox *combo = [self comboBox]; /* (its action may let it go) */
    NSString *before = combo.stringValue;
    if (![combo _showModernList:button]) return NO;
    /* as with the system's list, the chosen text is selected */
    if ([self field] && [self hasKeyboardFocus] && ![combo.stringValue isEqualToString:before]) {
        SendMessageW(edit, EM_SETSEL, 0, -1);
    }
    return YES;
}

/* A press on the arrow, and another program which reads the screen (it does not wait for the choice) */
- (BOOL)ownMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    if (!_CRModernMenusInUse()) return NO;
    *result = 0;
    switch (message) {
        case WM_LBUTTONDOWN:
        case WM_LBUTTONDBLCLK: {
            COMBOBOXINFO info = { .cbSize = sizeof(info) };
            POINT p = { (short)LOWORD(lparam), (short)HIWORD(lparam) };
            if (!GetComboBoxInfo(hwnd, &info) || !PtInRect(&info.rcButton, p)) return NO;
            if (![self hasKeyboardFocus]) SetFocus(hwnd); /* (which gives it to the edit) */
            return [self showModernList:CRButtonPrimary];
        }
        case CB_SHOWDROPDOWN:
            if (!wparam || !PostMessageW(hwnd, CR_WM_SHOW_LIST, 0, 0)) return NO;
            *result = TRUE;
            return YES;
        case CR_WM_SHOW_LIST:
            [self showModernList:0];
            return YES;
        default:
            return NO;
    }
}

- (BOOL)keyBeforeWindow:(WPARAM)key {
    /* (the system's combo box opens its list with F4 by itself) */
    if (key == VK_F4 && GetKeyState(VK_MENU) >= 0 && GetKeyState(VK_CONTROL) >= 0 && [self showModernList:0]) return YES;
    if ((key == VK_DOWN || key == VK_UP) && ![self dropped] && GetKeyState(VK_CONTROL) >= 0 &&
        GetKeyState(VK_SHIFT) >= 0) {
        if ([self showModernList:0]) return YES;
        SendMessageW(hwnd, CB_SHOWDROPDOWN, TRUE, 0);
        return YES;
    }
    /* Return takes the highlighted item, Escape none (the combo box of every system does not do so by itself) */
    if ((key == VK_RETURN || key == VK_ESCAPE) && [self dropped]) {
        NSInteger index = SendMessageW(hwnd, CB_GETCURSEL, 0, 0);
        if (key == VK_ESCAPE) cancelled = YES;
        else [self choose:index];
        SendMessageW(hwnd, CB_SHOWDROPDOWN, FALSE, 0);
        return YES;
    }
    return NO;
}

/* (neither the window's buttons nor the field's own Return) */
- (BOOL)keyGoesToControl {
    return [self dropped];
}

- (BOOL)hasKeyboardFocus {
    HWND now = GetFocus();
    return now && (now == hwnd || IsChild(hwnd, now));
}

/* The edit of a combo box shows its selection also without the focus (ES_NOHIDESEL), and the combo box selects all of
   the text when it is resized or an item is set: without the focus nothing is selected, as on macOS */
- (void)dropSelectionWithoutFocus {
    if (edit && edit != hwnd && ![self hasKeyboardFocus]) SendMessageW(edit, EM_SETSEL, 0, 0);
}

- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    if (message == EM_SETSEL && (wparam || lparam) && ![self hasKeyboardFocus]) {
        *result = 0;
        return YES;
    }
    if (message == WM_SIZE || message == WM_ENABLE) {
        /* (the combo box does its part after this) */
        __weak _CRWin32Combo *weakSelf = self;
        _crb_app_perform_when_idle(^{
            [weakSelf dropSelectionWithoutFocus];
        });
    }
    /* the edit's frame is the combo box's: nothing of an entry's own bezel */
    if (message == WM_NCCALCSIZE || message == WM_NCPAINT || message == WM_NCHITTEST) return NO;
    /* the wheel does not change the value of a closed combo box, as on macOS */
    if (message == WM_MOUSEWHEEL && ![self dropped]) {
        *result = 0;
        return YES;
    }
    return [super nativeMessage:message wparam:wparam lparam:lparam result:result];
}

/* The focus moving between the combo box and its edit is not the field's losing it */
- (void)focusChanged:(BOOL)focused {
    HWND now = GetFocus();
    if (!focused && now && (now == hwnd || IsChild(hwnd, now))) return;
    /* (a window which is left keeps its selection for when it is back) */
    if (!focused && !windowLeft) SendMessageW(edit, EM_SETSEL, 0, 0);
    [super focusChanged:focused];
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    if (!vertical) {
        [super measureVertical:vertical forSize:forSize minimum:minimum natural:natural];
        return;
    }
    _cr_win32_native_apply_font(self, _cr_win32_peer_scale(self));
    *minimum = *natural = (int)ceil([self closedHeight] / fontScale);
}

/* The window of a combo box includes its list; the closed control sits in the middle of the frame */
- (RECT)nativeRectForFrame:(RECT)frame scale:(double)scale {
    (void)scale;
    int closed = [self closedHeight];
    frame.top += (frame.bottom - frame.top - closed) / 2;
    frame.bottom = frame.top + closed + 8 * (int)SendMessageW(hwnd, CB_GETITEMHEIGHT, 0, 0);
    return frame;
}

@end

CRViewPeer _crb_combo_box_create(void *comboBox) {
    _CRWin32Combo *c = [[_CRWin32Combo alloc] init];
    c->view = comboBox;
    _cr_win32_native_create(c, L"COMBOBOX", CBS_DROPDOWN | CBS_AUTOHSCROLL | WS_VSCROLL | WS_TABSTOP, 0);
    COMBOBOXINFO info = { .cbSize = sizeof(info) };
    if (c->hwnd && GetComboBoxInfo(c->hwnd, &info) && info.hwndItem) {
        c->edit = info.hwndItem;
        _cr_win32_native_attach(c, c->edit);
    } else {
        c->edit = c->hwnd;
    }
    SendMessageW(c->hwnd, CB_LIMITTEXT, 0, 0);
    return (CRViewPeer)CFBridgingRetain(c);
}

static _CRWin32Combo *_cr_combo(CRViewPeer peer) {
    _CRWin32View *v = peer ? _cr_win32_view(peer) : nil;
    return [v isKindOfClass:[_CRWin32Combo class]] ? (_CRWin32Combo *)v : nil;
}

void _crb_combo_box_set_items(CRViewPeer peer, NSArray<NSString *> *titles) {
    _CRWin32Combo *c = _cr_combo(peer);
    if (!c) return;
    SendMessageW(c->hwnd, CB_RESETCONTENT, 0, 0);
    for (NSString *title in titles) {
        WCHAR *wide = _cr_win32_wstring(title);
        SendMessageW(c->hwnd, CB_ADDSTRING, 0, (LPARAM)wide);
        free(wide);
    }
    c->text = _cr_win32_window_text(c->hwnd);
    _cr_win32_control_changed(c);
}

void _crb_combo_box_select(CRViewPeer peer, NSInteger index) {
    _CRWin32Combo *c = _cr_combo(peer);
    if (!c) return;
    /* (CB_SETCURSEL puts the item's text into the edit, -1 empties it: the text is the caller's) */
    NSString *text = _cr_win32_window_text(c->hwnd);
    SendMessageW(c->hwnd, CB_SETCURSEL, (WPARAM)index, 0);
    WCHAR *wide = _cr_win32_wstring(text);
    SetWindowTextW(c->hwnd, wide);
    free(wide);
    c->text = text;
    [c dropSelectionWithoutFocus];
}

void _crb_combo_box_set_visible_items(CRViewPeer peer, NSInteger count) {
    _CRWin32Combo *c = _cr_combo(peer);
    if (c && count > 0) SendMessageW(c->hwnd, CB_SETMINVISIBLE, (WPARAM)count, 0);
}

CRViewPeer _crb_field_create(void *field) {
    return (CRViewPeer)CFBridgingRetain(_cr_new_entry(field, NO));
}

CRViewPeer _crb_search_field_create(void *field) {
    return (CRViewPeer)CFBridgingRetain(_cr_new_entry(field, YES));
}

void _crb_field_release(CRViewPeer peer, void *field) {
    (void)field;
    _CRWin32Entry *e = _cr_entry(peer);
    if (e) e->released = YES; /* a label is released here too */
}

static void _cr_change_style(HWND hwnd, int index, LONG_PTR clear, LONG_PTR set) {
    LONG_PTR style = GetWindowLongPtrW(hwnd, index);
    SetWindowLongPtrW(hwnd, index, (style & ~clear) | set);
    SetWindowPos(hwnd, NULL, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    InvalidateRect(hwnd, NULL, TRUE);
}

void _crb_field_set_secure(CRViewPeer peer) {
    _CRWin32Entry *e = _cr_entry(peer);
    if (!e) return;
    _cr_change_style(e->edit, GWL_STYLE, 0, ES_PASSWORD);
    SendMessageW(e->edit, EM_SETPASSWORDCHAR, 0x2022, 0);
}

/* --- Text and appearance --- */

NSString *_crb_field_text(CRViewPeer peer, BOOL isLabel) {
    return isLabel ? _cr_label(peer)->text : _cr_win32_window_text(_cr_entry(peer)->hwnd);
}

BOOL _crb_field_set_text(CRViewPeer peer, BOOL isLabel, NSString *text) {
    if (isLabel) {
        _CRWin32Label *label = _cr_label(peer);
        if ([label->text isEqualToString:text ?: @""]) return NO;
        label->text = [text copy] ?: @"";
        _cr_win32_control_changed(label);
        return NO;
    }
    _CRWin32Entry *e = _cr_entry(peer);
    BOOL changed = ![_cr_win32_window_text(e->hwnd) isEqualToString:text ?: @""];
    if (!changed) return NO;
    WCHAR *wide = _cr_win32_wstring(text ?: @"");
    SetWindowTextW(e->hwnd, wide); /* EN_CHANGE, which the field knows to be the program's */
    free(wide);
    e->text = _cr_win32_window_text(e->hwnd);
    if (e->inert) _cr_win32_control_changed(e);
    return YES;
}

void _crb_label_set_wrap(CRViewPeer peer) {
    _cr_label(peer)->wraps = YES;
    _cr_win32_control_changed(_cr_label(peer));
}

void _crb_label_set_line_break_mode(CRViewPeer peer, NSUInteger mode) {
    _CRWin32Label *label = _cr_label(peer);
    if (label->lineBreakMode == mode) return;
    label->lineBreakMode = mode;
    _cr_win32_control_changed(label);
}

void _crb_field_set_alignment(CRViewPeer peer, BOOL isLabel, NSTextAlignment alignment) {
    if (isLabel) {
        _cr_label(peer)->alignment = alignment;
        _cr_win32_control_changed(_cr_label(peer));
        return;
    }
    _CRWin32Entry *e = _cr_entry(peer);
    e->alignment = alignment;
    _cr_change_style(e->edit, GWL_STYLE, ES_CENTER | ES_RIGHT,
                     alignment == NSTextAlignmentCenter ? ES_CENTER
                     : alignment == NSTextAlignmentRight ? ES_RIGHT : 0);
}

NSString *_crb_field_placeholder(CRViewPeer peer) {
    return _cr_entry(peer)->placeholder;
}

void _crb_field_set_placeholder(CRViewPeer peer, NSString *placeholder) {
    _CRWin32Entry *e = _cr_entry(peer);
    e->placeholder = [placeholder copy];
    InvalidateRect(e->edit, NULL, TRUE);
}

NSString *_crb_search_field_placeholder(CRViewPeer peer) {
    return _crb_field_placeholder(peer);
}

void _crb_search_field_set_placeholder(CRViewPeer peer, NSString *placeholder) {
    _crb_field_set_placeholder(peer, placeholder);
}

void _crb_field_set_editable(CRViewPeer peer, BOOL editable) {
    _CRWin32Entry *e = _cr_entry(peer);
    e->editable = editable;
    SendMessageW(e->edit, EM_SETREADONLY, !editable, 0);
    _cr_win32_control_changed(e);
}

int _crb_field_text_width(CRViewPeer peer) {
    _CRWin32Entry *e = _cr_entry(peer);
    CRTextLayoutRef layout = _crb_text_create(NULL, _cr_win32_window_text(e->hwnd), _cr_win32_font_family(e),
                                              e->fontSize, e->fontBold, CRTextAlignmentLeft, 0);
    int width = (int)ceil(_crb_text_size(layout).width);
    _crb_text_release(layout);
    return width + ([e isStaticText] ? 2 * CR_LABEL_PADDING : 2);
}

void _crb_field_set_width(CRViewPeer peer, CRFieldWidth width) {
    _CRWin32Entry *e = _cr_entry(peer);
    if (!e || e->widthMode == width) return;
    e->widthMode = width;
    _cr_win32_control_changed(e);
}

void _crb_field_set_on_emphasized(CRViewPeer peer, BOOL on) {
    /* (the paint reads the field's state: -[NSTextField _onEmphasizedBackground]) */
    (void)peer;
    (void)on;
}

void _crb_field_set_text_color(CRViewPeer peer, NSColor *color) {
    /* (the paint reads the field's colour: -[NSTextField _explicitTextColor], _cr_win32_text_color) */
    (void)peer;
    (void)color;
}

void _crb_field_clear_selection(CRViewPeer peer) {
    _CRWin32Entry *e = _cr_entry(peer);
    if (e && e->edit) SendMessageW(e->edit, EM_SETSEL, (WPARAM)-1, 0); /* (-1: no selection, the caret stays) */
}

void _crb_field_select_from_beginning(CRViewPeer peer) {
    /* (nothing more: the EDIT may scroll to the end here, unlike AppKit's field, and shows the beginning after the edit) */
    _crb_edit_perform(peer, @selector(selectAll:));
}

void _crb_field_show_beginning(CRViewPeer peer) {
    (void)peer; /* (the EDIT does it by itself) */
}

/* (an EDIT counts UTF-16 units, as the range does) */
void _crb_field_set_selection(CRViewPeer peer, NSRange range) {
    _CRWin32Entry *e = _cr_entry(peer);
    if (!e || !e->edit) return;
    SendMessageW(e->edit, EM_SETSEL, (WPARAM)range.location, (LPARAM)NSMaxRange(range));
    SendMessageW(e->edit, EM_SCROLLCARET, 0, 0);
}

void _crb_field_set_look(CRViewPeer peer, BOOL plain, BOOL inert, BOOL idleCell) {
    _CRWin32Entry *e = _cr_entry(peer);
    if (!e) return;
    if (e->plain != plain) {
        e->plain = plain;
        _cr_change_style(e->hwnd, GWL_EXSTYLE, plain ? WS_EX_CLIENTEDGE : 0, plain ? 0 : WS_EX_CLIENTEDGE);
    }
    e->inert = inert || idleCell; /* (a cell of a table is text until it is edited) */
    e->editsText = !e->inert;
    _cr_win32_control_changed(e);
}

/* (Return in the field of a cell is the cell's before the window's buttons: -keyBeforeWindow:) */
void _crb_view_set_keeps_return(CRViewPeer peer, BOOL keeps) { (void)peer; (void)keeps; }
BOOL _crb_view_keeps_return(CRViewPeer peer) { (void)peer; return NO; }

/* --- The Edit menu's actions --- */

BOOL _crb_edit_validate(CRViewPeer peer, SEL action) {
    if (peer && _cr_win32_is_text_view(_cr_win32_view(peer))) {
        return _cr_win32_text_view_validate(_cr_win32_view(peer), action);
    }
    _CRWin32Entry *e = _cr_entry(peer);
    if (!e) return NO;
    const char *name = sel_getName(action);
    BOOL editable = e->editable && e->enabled;
    DWORD from = 0, to = 0;
    SendMessageW(e->edit, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
    if (strcmp(name, "cut:") == 0 || strcmp(name, "delete:") == 0) return editable && from != to;
    if (strcmp(name, "copy:") == 0) return from != to;
    if (strcmp(name, "paste:") == 0) return editable && IsClipboardFormatAvailable(CF_UNICODETEXT);
    if (strcmp(name, "selectAll:") == 0) return GetWindowTextLengthW(e->hwnd) > 0;
    return NO; /* (undo and redo: a field's changes are undone with its window's undo manager, NSTextField.m) */
}

void _crb_edit_perform(CRViewPeer peer, SEL action) {
    if (peer && _cr_win32_is_text_view(_cr_win32_view(peer))) {
        _cr_win32_text_view_perform(_cr_win32_view(peer), action);
        return;
    }
    _CRWin32Entry *e = _cr_entry(peer);
    if (!e || !_crb_edit_validate(peer, action)) return;
    const char *name = sel_getName(action);
    if (strcmp(name, "cut:") == 0) SendMessageW(e->edit, WM_CUT, 0, 0);
    else if (strcmp(name, "copy:") == 0) SendMessageW(e->edit, WM_COPY, 0, 0);
    else if (strcmp(name, "paste:") == 0) SendMessageW(e->edit, WM_PASTE, 0, 0);
    else if (strcmp(name, "selectAll:") == 0) SendMessageW(e->edit, EM_SETSEL, 0, -1);
    else if (strcmp(name, "delete:") == 0) SendMessageW(e->edit, WM_CLEAR, 0, 0);
}

/* (Windows gives a program no names for them. The shared code has its own for the others.) */
NSString *_crb_edit_title(SEL action) {
    if (sel_isEqual(action, @selector(undo:))) return _CRLocalized(@"Undo");
    if (sel_isEqual(action, @selector(delete:))) return _CRLocalized(@"&Delete");
    return nil;
}

/* The system asks for the menu when the secondary button is up again, or (lparam is -1) for Shift+F10 and the menu key:
   then it opens below the text cursor of a text view, or below a field */
BOOL _cr_win32_show_text_menu(_CRWin32Control *peer, HWND edit, LPARAM lparam) {
    NSView *view = _cr_win32_view_nsview(peer);
    _CRWin32Window *w = _cr_win32_view_window(peer);
    if (!view || !w || !w->hwnd || !_CRModernMenusInUse()) return NO;
    if (GetFocus() != edit) SetFocus(edit); /* (what is selected stays) */
    if (lparam == -1 && !_cr_win32_is_text_view(peer)) return _CRTextMenuShow(view, view.bounds, CRPopupSideBelow, 0);
    RECT r = { (short)LOWORD(lparam), (short)HIWORD(lparam), (short)LOWORD(lparam), (short)HIWORD(lparam) };
    MapWindowPoints(NULL, edit, (POINT *)&r, 2);
    if (lparam == -1) {
        GUITHREADINFO info = { .cbSize = sizeof(info) };
        RECT client;
        GetClientRect(edit, &client);
        SetRect(&r, 0, 0, 0, 0);
        if (GetGUIThreadInfo(GetCurrentThreadId(), &info) && info.hwndCaret == edit) r = info.rcCaret;
        /* (it may be scrolled away) */
        LONG height = r.bottom - r.top;
        r.left = r.right = MAX(MIN(r.left, client.right), 0);
        r.top = MAX(MIN(r.top, client.bottom - height), 0);
        r.bottom = r.top + height;
    }
    MapWindowPoints(edit, w->hwnd, (POINT *)&r, 2);
    double scale = _cr_win32_window_scale(w);
    int x, y;
    _cr_win32_view_origin(peer, &x, &y);
    NSRect rect = NSMakeRect(r.left / scale - x, r.top / scale - y, 0.0, (r.bottom - r.top) / scale);
    if (!view.isFlipped) rect.origin.y = view.bounds.size.height - NSMaxY(rect);
    return _CRTextMenuShow(view, rect, lparam == -1 ? CRPopupSideBelow : CRPopupSideAtPoint, 0);
}

#endif /* _WIN32 */
