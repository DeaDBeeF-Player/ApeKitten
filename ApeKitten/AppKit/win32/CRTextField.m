/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Text fields on Windows (backend/_crb_control.h). A label paints its text itself (GDI+), wrapped at the words when
 * asked to. An entry or a search field is an EDIT; one which looks and behaves like text (inert) paints itself as a
 * label does. The Edit menu's actions work on the EDIT. Fields as table cells are stubs (CRStubs.m).
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../backend/_crb_theme.h"
#import "../backend/_crb_text.h"
#import <objc/runtime.h>
#include <math.h>
#include <string.h>

#define CR_SEARCH_TIMER 0x4352
#define CR_SEARCH_DELAY 150 /* ms, as a GtkSearchEntry waits */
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
    CRTextLayoutRef layout = _crb_text_create(c, string, _cr_win32_font_family(peer), peer->fontSize, peer->fontBold,
                                              a, width);
    NSSize size = _crb_text_size(layout);
    CRThemeRGB fg = _crb_theme()->windowForeground;
    CGFloat rgba[4] = { fg.r, fg.g, fg.b, 1.0 };
    _cr_win32_text_color(peer, [peer onEmphasizedSelection], rgba);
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
    CRFieldWidth widthMode;
    NSTextAlignment alignment;
    NSString *placeholder;
    NSString *text; /* what the control holds, to tell what changes it */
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
    else [field _peerUnfocused];
}

- (BOOL)nativeKey:(WPARAM)key {
    if (key == 'A' && GetKeyState(VK_CONTROL) < 0 && GetKeyState(VK_MENU) >= 0) {
        SendMessageW(hwnd, EM_SETSEL, 0, -1); /* not every EDIT does it */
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
    (void)lparam;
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
        if (!plain) h = h + 8 < 23 ? 23 : h + 8;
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
    return (CRViewPeer)CFBridgingRetain(label);
}

static _CRWin32Entry *_cr_new_entry(void *field, BOOL search) {
    _CRWin32Entry *e = [[_CRWin32Entry alloc] init];
    e->view = field;
    e->search = search;
    _cr_win32_native_create(e, L"EDIT", ES_AUTOHSCROLL | WS_TABSTOP, WS_EX_CLIENTEDGE);
    SendMessageW(e->hwnd, EM_SETLIMITTEXT, 0, 0);
    return e;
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
    _cr_change_style(e->hwnd, GWL_STYLE, 0, ES_PASSWORD);
    SendMessageW(e->hwnd, EM_SETPASSWORDCHAR, 0x2022, 0);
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
    _cr_change_style(e->hwnd, GWL_STYLE, ES_CENTER | ES_RIGHT,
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
    SendMessageW(e->hwnd, EM_SETCUEBANNER, TRUE, (LPARAM)wide); /* TRUE: with the focus too */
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
    SendMessageW(e->hwnd, EM_SETREADONLY, !editable, 0);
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
    SendMessageW(e->hwnd, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
    if (strcmp(name, "cut:") == 0 || strcmp(name, "delete:") == 0) return editable && from != to;
    if (strcmp(name, "copy:") == 0) return from != to;
    if (strcmp(name, "paste:") == 0) return editable && IsClipboardFormatAvailable(CF_UNICODETEXT);
    if (strcmp(name, "selectAll:") == 0) return GetWindowTextLengthW(e->hwnd) > 0;
    if (strcmp(name, "undo:") == 0) return editable && SendMessageW(e->hwnd, EM_CANUNDO, 0, 0) != 0;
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
    if (strcmp(name, "cut:") == 0) SendMessageW(e->hwnd, WM_CUT, 0, 0);
    else if (strcmp(name, "copy:") == 0) SendMessageW(e->hwnd, WM_COPY, 0, 0);
    else if (strcmp(name, "paste:") == 0) SendMessageW(e->hwnd, WM_PASTE, 0, 0);
    else if (strcmp(name, "selectAll:") == 0) SendMessageW(e->hwnd, EM_SETSEL, 0, -1);
    else if (strcmp(name, "delete:") == 0) SendMessageW(e->hwnd, WM_CLEAR, 0, 0);
    else if (strcmp(name, "undo:") == 0) SendMessageW(e->hwnd, EM_UNDO, 0, 0);
}

@implementation NSTextField (CRUndo)
- (void)undo:(id)sender {
    (void)sender;
    _crb_edit_perform(_peer, @selector(undo:));
}
@end

#endif /* _WIN32 */
