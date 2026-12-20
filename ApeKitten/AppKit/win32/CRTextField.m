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
#import "../_CRTables.h"
#import "../backend/_crb_theme.h"
#import "../backend/_crb_text.h"
#import <objc/runtime.h>
#include <math.h>
#include <string.h>

#define CR_SEARCH_TIMER 0x4352
#define CR_SEARCH_DELAY 150 /* ms, as a GtkSearchEntry waits */
#define CR_EDIT_TIMER 0x4353 /* a click on a selected row: editing starts unless it was a double click */
#define CR_ENTRY_WIDTH 150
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
    if (!wraps) return;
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
    NSColor *color = [field isKindOfClass:[NSTextField class]] ? ((NSTextField *)field).textColor : nil;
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

- (void)paintInContext:(CGContextRef)c {
    int room = width - 2 * CR_LABEL_PADDING;
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, CR_LABEL_PADDING, 0);
    _cr_paint_text(self, c, [self textWrappedTo:room], alignment, room, height);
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
    DWORD armedClick; /* the time of the click which CR_EDIT_TIMER follows */
}
@end

static BOOL _cr_cell_key(_CRWin32Entry *e, NSTextField *field, WPARAM key);
static void _cr_cell_timer(_CRWin32Entry *e);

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
    text = now;
    if (inert) _cr_win32_control_changed(self);
    if (search) {
        SetTimer(hwnd, CR_SEARCH_TIMER, CR_SEARCH_DELAY, NULL);
        [(NSSearchField *)[self field] _searchTextChanged];
    } else {
        [(NSTextField *)[self field] _textChangedByUser];
    }
}

- (void)focusChanged:(BOOL)focused {
    NSTextField *field = [self field];
    if (focused) [field _peerFocused];
    else if (!windowLeft) [field _peerUnfocused];
}

- (void)focusedByProgram {
    if (!inert) SendMessageW(edit, EM_SETSEL, 0, -1);
}

- (BOOL)keyBeforeWindow:(WPARAM)key {
    NSTextField *field = [self field];
    return !search && field && field->_cellEditing && _cr_cell_key(self, field, key);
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

- (BOOL)nativeKey:(WPARAM)key {
    if (key == 'A' && GetKeyState(VK_CONTROL) < 0 && GetKeyState(VK_MENU) >= 0) {
        SendMessageW(edit, EM_SETSEL, 0, -1); /* not every EDIT does it */
        return YES;
    }
    if (key != VK_RETURN) return NO;
    NSTextField *field = [self field];
    if (search) {
        KillTimer(hwnd, CR_SEARCH_TIMER);
        [(NSSearchField *)field _sendSearchAction];
    } else {
        [field _textEndedEditing];
        [field _sendFieldAction];
        [field _cellReturnPressed];
    }
    return YES;
}

- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    *result = 0;
    /* what an EDIT of one line has no use for: it would beep */
    if (message == WM_CHAR && (wparam == '\r' || wparam == '\n' || wparam == 0x1b || wparam == '\t' || wparam == 1)) {
        return YES;
    }
    if (message == WM_TIMER && wparam == CR_SEARCH_TIMER) {
        KillTimer(hwnd, CR_SEARCH_TIMER);
        [(NSSearchField *)[self field] _searchDelayElapsed];
        return YES;
    }
    if (message == WM_TIMER && wparam == CR_EDIT_TIMER) {
        _cr_cell_timer(self);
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

/* Where it is shown decides whether it is a cell of a table */
- (void)syncNativeAtScale:(double)scale x:(int)px y:(int)py shown:(BOOL)shown {
    if (!search) [(NSTextField *)[self field] _cellMapped];
    [super syncNativeAtScale:scale x:px y:py shown:shown];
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
    return (CRViewPeer)CFBridgingRetain(label);
}

static _CRWin32Entry *_cr_new_entry(void *field, BOOL search) {
    _CRWin32Entry *e = [[_CRWin32Entry alloc] init];
    e->view = field;
    e->search = search;
    _cr_win32_native_create(e, L"EDIT", ES_AUTOHSCROLL | WS_TABSTOP, WS_EX_CLIENTEDGE);
    e->edit = e->hwnd;
    SendMessageW(e->edit, EM_SETLIMITTEXT, 0, 0);
    return e;
}

/* --- Combo boxes --- */

/* An entry whose native control is a combo box. The list is the system's: Down and Up open it, as they do on macOS;
   Return and Escape are its own while it is open. */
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

- (BOOL)keyBeforeWindow:(WPARAM)key {
    if ((key == VK_DOWN || key == VK_UP) && ![self dropped] && GetKeyState(VK_CONTROL) >= 0 &&
        GetKeyState(VK_SHIFT) >= 0) {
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
    WCHAR *wide = _cr_win32_wstring(placeholder ?: @"");
    SendMessageW(e->edit, EM_SETCUEBANNER, TRUE, (LPARAM)wide); /* TRUE: with the focus too */
    free(wide);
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

void _crb_field_set_look(CRViewPeer peer, BOOL plain, BOOL inert, BOOL idleCell) {
    _CRWin32Entry *e = _cr_entry(peer);
    if (!e) return;
    if (e->plain != plain) {
        e->plain = plain;
        _cr_change_style(e->hwnd, GWL_EXSTYLE, plain ? WS_EX_CLIENTEDGE : 0, plain ? 0 : WS_EX_CLIENTEDGE);
    }
    e->inert = inert || idleCell;
    e->editsText = !e->inert;
    _cr_win32_control_changed(e);
}

/* --- A field as the cell of a table --- */

/* The one which is edited: there is only one at a time */
static __weak NSTextField *g_editing;

BOOL _crb_field_is_in_table(CRViewPeer peer) {
    _CRWin32Entry *e = _cr_entry(peer);
    return e && _cr_win32_table_row_of(e, NULL) != nil;
}

/* Text which is painted and takes neither the focus nor the pointer */
static void _cr_cell_make_inert(_CRWin32Entry *e, BOOL inert) {
    e->editable = !inert;
    SendMessageW(e->hwnd, EM_SETREADONLY, inert, 0);
    if (e->inert == inert) return;
    e->inert = inert;
    e->editsText = !inert;
    if (inert && e->hwnd) ShowWindow(e->hwnd, SW_HIDE);
    _cr_win32_control_changed(e);
}

void _crb_cell_set_table_text(CRViewPeer peer) {
    _CRWin32Entry *e = _cr_entry(peer);
    if (e) _cr_cell_make_inert(e, YES);
}

void _crb_cell_enter(CRViewPeer peer, void *field) {
    (void)peer;
    (void)field; /* -_endCellEditing, which follows, makes it inert */
}

void _crb_cell_leave(CRViewPeer peer, BOOL editable) {
    _CRWin32Entry *e = _cr_entry(peer);
    if (!e) return;
    _cr_cell_make_inert(e, NO);
    _crb_field_set_editable(peer, editable);
}

void _crb_cell_will_begin(CRViewPeer peer, NSTextField *field) {
    (void)peer;
    NSTextField *other = g_editing;
    if (other && other != field && other->_cellEditing) [other _endCellEditing];
    g_editing = field;
}

void _crb_cell_begin(CRViewPeer peer) {
    _CRWin32Entry *e = _cr_entry(peer);
    if (!e) return;
    _cr_cell_make_inert(e, NO);
    SendMessageW(e->hwnd, EM_SETMARGINS, EC_LEFTMARGIN | EC_RIGHTMARGIN,
                 MAKELPARAM((int)(CR_LABEL_PADDING * _cr_win32_peer_scale(e) + 0.5),
                            (int)(CR_LABEL_PADDING * _cr_win32_peer_scale(e) + 0.5)));
    SendMessageW(e->hwnd, EM_EMPTYUNDOBUFFER, 0, 0);
    _CRWin32Window *w = _cr_win32_view_window(e);
    if (!w) return;
    /* the control has to be shown to take the keyboard */
    _cr_win32_window_layout_if_needed(w);
    _cr_win32_table_scroll_to(_cr_win32_table_row_of(e, NULL));
    _cr_win32_window_layout_if_needed(w);
    _cr_win32_window_set_focus(w, e);
    [e focusedByProgram];
}

BOOL _crb_cell_end(CRViewPeer peer, void *field, BOOL wasEditing) {
    _CRWin32Entry *e = _cr_entry(peer);
    if (!e) return NO;
    NSTextField *control = (__bridge NSTextField *)field;
    if (g_editing == control) g_editing = nil;
    KillTimer(e->hwnd, CR_EDIT_TIMER);
    if (wasEditing) {
        [control _textEndedEditing]; /* (no focus event comes to a window which is not active) */
        _CRWin32View *table = nil;
        _cr_win32_table_row_of(e, &table);
        _CRWin32Window *w = _cr_win32_view_window(e);
        /* the keyboard goes back to the table, unless it has gone elsewhere */
        if (w && table && w->focus == e) _cr_win32_window_set_focus(w, table);
    }
    if (control->_cellMode) _cr_cell_make_inert(e, YES);
    return NO;
}

/* The editable cells of a row, from left to right */
static void _cr_cell_collect(_CRWin32View *v, NSMutableArray<_CRWin32Entry *> *out) {
    if (!v->visible) return;
    if ([v isKindOfClass:[_CRWin32Entry class]]) {
        NSTextField *field = [(_CRWin32Entry *)v field];
        if (!field || ((_CRWin32Entry *)v)->search) return;
        [field _cellMapped]; /* (a row which was not laid out yet) */
        if (field->_cellMode && field.enabled) {
            int x, y, ox, oy;
            _cr_win32_view_origin(v, &x, &y);
            NSUInteger at = out.count;
            while (at > 0 && (_cr_win32_view_origin(out[at - 1], &ox, &oy), ox > x)) at--;
            [out insertObject:(_CRWin32Entry *)v atIndex:at];
        }
        return;
    }
    for (_CRWin32View *child in [v->children copy]) _cr_cell_collect(child, out);
}

static BOOL _cr_cell_start(_CRWin32Entry *e) {
    NSTextField *field = e ? [e field] : nil;
    if (!field) return NO;
    [field _beginCellEditing];
    return field->_cellEditing;
}

BOOL _cr_win32_cell_edit_row(_CRWin32View *row) {
    NSMutableArray<_CRWin32Entry *> *cells = [NSMutableArray array];
    _CRWin32Window *w = _cr_win32_view_window(row);
    if (w) _cr_win32_window_layout_if_needed(w);
    _cr_cell_collect(row, cells);
    return cells.count && _cr_cell_start(cells.firstObject);
}

BOOL _cr_win32_cell_click(_CRWin32Window *w, _CRWin32View *hit, int clicks, BOOL wasSelected) {
    if (![hit isKindOfClass:[_CRWin32Entry class]]) return NO;
    _CRWin32Entry *e = (_CRWin32Entry *)hit;
    NSTextField *field = [e field];
    if (!field || !field->_cellMode || field->_cellEditing || !field.enabled) return NO;
    KillTimer(e->hwnd, CR_EDIT_TIMER);
    if (clicks == 2) {
        /* once the press has been handled, which gives the focus to the table */
        _crb_app_perform_when_idle(^{
            [field _beginCellEditing];
        });
        return YES;
    }
    if (clicks == 1 && wasSelected) {
        e->armedClick = w->clickTime;
        SetTimer(e->hwnd, CR_EDIT_TIMER, GetDoubleClickTime(), NULL);
    }
    return NO;
}

/* A double click did not follow: the click on the selected row edits, unless something else has happened since */
static void _cr_cell_timer(_CRWin32Entry *e) {
    KillTimer(e->hwnd, CR_EDIT_TIMER);
    _CRWin32View *table = nil, *row = _cr_win32_table_row_of(e, &table);
    _CRWin32Window *w = _cr_win32_view_window(e);
    if (!w || !row || w->pressActive || w->focus != table || w->clickTime != e->armedClick ||
        w->clickButton != CRButtonPrimary || !_cr_win32_table_only_selected(row)) {
        return;
    }
    _cr_cell_start(e);
}

/* The keys which end the editing, or move it: before the window's buttons and its Tab */
static BOOL _cr_cell_key(_CRWin32Entry *e, NSTextField *field, WPARAM key) {
    if (GetKeyState(VK_CONTROL) < 0 || GetKeyState(VK_MENU) < 0) return NO;
    if (key == VK_ESCAPE) {
        [field _cancelCellEditing];
    } else if (key == VK_RETURN) {
        /* the end of editing sends the action of a changed text; Return sends it for an unchanged one too */
        BOOL same = [field.stringValue isEqualToString:field->_cellOriginal ?: @""];
        [field _endCellEditing];
        if (same) [field _sendFieldAction];
    } else if (key == VK_TAB) {
        /* to the next editable cell of the row; past the last one the table has the focus */
        BOOL backward = GetKeyState(VK_SHIFT) < 0;
        _CRWin32View *table = nil, *row = _cr_win32_table_row_of(e, &table);
        NSMutableArray<_CRWin32Entry *> *cells = [NSMutableArray array];
        if (row) _cr_cell_collect(row, cells);
        NSUInteger at = [cells indexOfObject:e];
        NSInteger index = row ? _cr_win32_table_row_index(row) : -1;
        NSInteger to = at == NSNotFound ? -1 : (NSInteger)at + (backward ? -1 : 1);
        [field _endCellEditing];
        /* (the program may have reloaded the table) */
        _CRWin32View *now = table ? _cr_win32_table_row(table, index) : nil;
        if (now && to >= 0) {
            [cells removeAllObjects];
            _cr_cell_collect(now, cells);
            if ((NSUInteger)to < cells.count) _cr_cell_start(cells[(NSUInteger)to]);
        }
    } else {
        return NO;
    }
    return YES;
}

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
    if (strcmp(name, "undo:") == 0) return editable && SendMessageW(e->edit, EM_CANUNDO, 0, 0) != 0;
    return NO; /* an EDIT has no redo */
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
    else if (strcmp(name, "undo:") == 0) SendMessageW(e->edit, EM_UNDO, 0, 0);
}

@implementation NSTextField (CRUndo)
- (void)undo:(id)sender {
    (void)sender;
    _crb_edit_perform(_peer, @selector(undo:));
}
@end

#endif /* _WIN32 */
