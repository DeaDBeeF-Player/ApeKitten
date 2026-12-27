/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The text view on Windows (backend/_crb_textview.h): the system's rich edit control, which wraps at words and scrolls
 * itself (a child window as tall as a long text would pass the limits of window coordinates). What the program asks
 * about the whole document and the part of it which shows is worked out from where the control has the characters.
 *
 * The strings of the program are indexed by UTF-16 units (NSString's), as the control is, except that the control counts
 * one for a line break (CR LF of the program's text), and the helpers _cr_cp_of and _cr_offset_of convert.
 * The text the program gave is kept as it is (with its CR LF) until the user edits it.
 *
 * Also here: the context menu, and the find panel (-performFindPanelAction:), which is the system's Find dialog.
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../backend/_crb_textview.h"
#import "../backend/_crb_control.h"
#import "../backend/_crb_theme.h"
#import "../../Foundation/_CRLocalization.h"
#import <objc/runtime.h>
#include <richedit.h>
#include <commdlg.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <ole2.h>
#include <tom.h>

/* (a COM header brought along defines it as struct) */
#undef interface

#define CR_FIND_SUBCLASS_ID 7
/* AppKit's lineFragmentPadding: the text is this far from the sides */
#define CR_LINE_PADDING 5
#define CR_NO_SCROLL NSNotFound
#define CR_UNDO_STEPS 100

@interface _CRWin32TextColour : NSObject {
@public
    CHARRANGE range;
    NSColor *color;
}
@end

@implementation _CRWin32TextColour
@end

@interface _CRWin32Text : _CRWin32Control {
@public
    NSString *text; /* what the view holds, nil: the user has changed it and it is not read back yet */
    BOOL crlf;      /* the program's text has CR LF line breaks */
    BOOL editable, selectable, findable, allowsUndo, scroller;
    BOOL recoloured; /* the theme has changed since the text was set: undo steps may have old colours */
    int programmatic;
    NSFont *textFont;
    NSColor *textColor, *backColor;
    CGFloat insetWidth, insetHeight;
    NSInteger pendingScroll; /* for when there is a size: CR_NO_SCROLL, -1 the end, or an offset */
    int sizedWidth, sizedHeight;
    NSMutableArray *ownColours; /* the parts which were appended with a colour of their own: _CRWin32TextColour */
}
- (NSString *)string;
- (void)apply;
- (void)scrollTo:(NSInteger)offset;
- (void)findNext:(BOOL)down matchCase:(BOOL)matchCase;
@end

/* --- Indexes --- */

/* The UTF-16 units of the control before the NSString index `offset` (also UTF-16 units; the control counts a CR LF
   as one; an index inside a surrogate pair is taken as after it) */
static LONG _cr_cp_of(NSString *string, NSUInteger offset) {
    const unsigned char *p = (const unsigned char *)string.UTF8String;
    LONG cp = 0;
    NSUInteger units = 0;
    for (NSUInteger i = 0; units < offset && p[i];) {
        if (p[i] == '\r' && p[i + 1] == '\n') {
            i += 2;
            units += 2;
            cp++;
        } else {
            NSUInteger width = p[i] >= 0xF0 ? 2 : 1;
            i++;
            while ((p[i] & 0xC0) == 0x80) i++;
            units += width;
            cp += (LONG)width;
        }
    }
    return cp;
}

/* The NSString index (UTF-16 units) of the control's position cp */
static NSUInteger _cr_offset_of(NSString *string, LONG cp) {
    const unsigned char *p = (const unsigned char *)string.UTF8String;
    NSUInteger units = 0;
    NSUInteger i = 0;
    for (LONG at = 0; at < cp && p[i];) {
        if (p[i] == '\r' && p[i + 1] == '\n') {
            i += 2;
            units += 2;
            at++;
        } else {
            NSUInteger width = p[i] >= 0xF0 ? 2 : 1;
            at += (LONG)width;
            units += width;
            i++;
            while ((p[i] & 0xC0) == 0x80) i++;
        }
    }
    return units;
}

/* --- The find panel --- */

static HWND g_findDialog, g_findOwner;
static HHOOK g_findHook;
static FINDREPLACEW g_find;
static WCHAR g_findWhat[256];
static __weak _CRWin32Text *g_findTarget;

static UINT _cr_find_message(void) {
    static UINT message;
    if (!message) message = RegisterWindowMessageW(FINDMSGSTRINGW);
    return message;
}

/* The dialog's own keys (Tab, Return, Escape), whichever loop takes the messages */
static LRESULT CALLBACK _cr_find_hook(int code, WPARAM wparam, LPARAM lparam) {
    MSG *msg = (MSG *)lparam;
    if (code >= 0 && wparam == PM_REMOVE && g_findDialog && msg->message >= WM_KEYFIRST && msg->message <= WM_KEYLAST &&
        (msg->hwnd == g_findDialog || IsChild(g_findDialog, msg->hwnd)) && IsDialogMessageW(g_findDialog, msg)) {
        msg->message = WM_NULL;
    }
    return CallNextHookEx(g_findHook, code, wparam, lparam);
}

static LRESULT CALLBACK _cr_find_owner_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                            DWORD_PTR data);

static void _cr_find_closed(void) {
    if (g_findHook) UnhookWindowsHookEx(g_findHook);
    g_findHook = NULL;
    if (g_findOwner) RemoveWindowSubclass(g_findOwner, _cr_find_owner_proc, CR_FIND_SUBCLASS_ID);
    g_findOwner = NULL;
    g_findDialog = NULL;
}

static LRESULT CALLBACK _cr_find_owner_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                            DWORD_PTR data) {
    (void)id;
    (void)data;
    if (message == _cr_find_message()) {
        const FINDREPLACEW *find = (const FINDREPLACEW *)lparam;
        if (find->Flags & FR_DIALOGTERM) {
            _cr_find_closed();
        } else if (find->Flags & FR_FINDNEXT) {
            _CRWin32Text *target = g_findTarget;
            [target findNext:(find->Flags & FR_DOWN) != 0 matchCase:(find->Flags & FR_MATCHCASE) != 0];
        }
        return 0;
    }
    if (message == WM_NCDESTROY) _cr_find_closed();
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

/* The hook procedure of the dialog, which makes it dark in the dark theme */
static UINT_PTR CALLBACK _cr_find_dialog_hook(HWND dialog, UINT message, WPARAM wparam, LPARAM lparam) {
    (void)lparam;
    if (message == WM_INITDIALOG) {
        _cr_win32_dark_dialog_begin(dialog);
        return TRUE; /* (the system shows it then) */
    }
    return (UINT_PTR)_cr_win32_dark_dialog_colours(message, (HDC)wparam);
}

void _cr_win32_find_theme_changed(void) {
    if (g_findDialog) _cr_win32_dark_dialog_update(g_findDialog);
}

static void _cr_find_show(_CRWin32Text *target) {
    g_findTarget = target;
    HWND owner = GetAncestor(target->hwnd, GA_ROOT);
    if (g_findDialog && g_findOwner == owner) {
        SetActiveWindow(g_findDialog);
        return;
    }
    if (g_findDialog) {
        DestroyWindow(g_findDialog);
        _cr_find_closed();
    }
    memset(&g_find, 0, sizeof(g_find));
    g_find.lStructSize = sizeof(g_find);
    g_find.hwndOwner = owner;
    g_find.lpstrFindWhat = g_findWhat;
    g_find.wFindWhatLen = sizeof(g_findWhat) / sizeof(WCHAR);
    g_find.Flags = FR_DOWN | FR_HIDEWHOLEWORD | FR_ENABLEHOOK;
    g_find.lpfnHook = _cr_find_dialog_hook;
    CR_ACTCTX_SCOPE;
    _cr_find_message();
    SetWindowSubclass(owner, _cr_find_owner_proc, CR_FIND_SUBCLASS_ID, 0);
    g_findOwner = owner;
    g_findDialog = FindTextW(&g_find);
    if (!g_findDialog) {
        _cr_find_closed();
        return;
    }
    g_findHook = SetWindowsHookExW(WH_GETMESSAGE, _cr_find_hook, NULL, GetCurrentThreadId());
}

/* --- The peer --- */

@implementation _CRWin32Text

- (CHARFORMATW)formatForFont:(NSFont *)typeface color:(NSColor *)color {
    CHARFORMATW f;
    memset(&f, 0, sizeof(f));
    f.cbSize = sizeof(f);
    f.dwMask = CFM_FACE | CFM_SIZE | CFM_COLOR | CFM_BOLD | CFM_ITALIC | CFM_CHARSET;
    double size = typeface ? typeface.pointSize : 12;
    f.yHeight = (LONG)(size * 15 + 0.5); /* a point of AppKit is a pixel at 96 dpi, which is 15 twips */
    f.dwEffects = (typeface.isBold ? CFE_BOLD : 0) | (typeface.isItalic ? CFE_ITALIC : 0);
    f.bCharSet = DEFAULT_CHARSET;
    NSString *family = typeface.fontName ?: _crb_system_font_family();
    if ([family isEqualToString:@"Monospace"] || [family isEqualToString:@"Menlo"]) family = @"Consolas";
    WCHAR *face = _cr_win32_wstring(family);
    if (face) wcsncpy(f.szFaceName, face, LF_FACESIZE - 1);
    free(face);
    CGFloat r, g, b, a;
    if (color) {
        [color getRed:&r green:&g blue:&b alpha:&a];
    } else {
        CRThemeRGB fg = _crb_theme()->viewForeground;
        r = fg.r;
        g = fg.g;
        b = fg.b;
    }
    f.crTextColor = RGB((int)(r * 255 + 0.5), (int)(g * 255 + 0.5), (int)(b * 255 + 0.5));
    return f;
}

- (LONG)length {
    GETTEXTLENGTHEX how = { GTL_NUMCHARS | GTL_PRECISE, 1200 };
    return (LONG)SendMessageW(hwnd, EM_GETTEXTLENGTHEX, (WPARAM)&how, 0);
}

- (NSString *)string {
    if (text) return text;
    LONG length = [self length];
    WCHAR *wide = calloc((size_t)length + 1, sizeof(WCHAR));
    if (!wide) return @"";
    GETTEXTEX how = { (DWORD)((size_t)(length + 1) * sizeof(WCHAR)), GT_DEFAULT, 1200, NULL, NULL };
    SendMessageW(hwnd, EM_GETTEXTEX, (WPARAM)&how, (LPARAM)wide);
    int bytes = WideCharToMultiByte(CP_UTF8, 0, wide, -1, NULL, 0, NULL, NULL);
    char *utf8 = bytes > 0 ? malloc((size_t)bytes) : NULL;
    NSString *read = nil;
    if (utf8 && WideCharToMultiByte(CP_UTF8, 0, wide, -1, utf8, bytes, NULL, NULL)) {
        read = [NSString stringWithUTF8String:utf8];
    }
    free(utf8);
    free(wide);
    read = [read ?: @"" stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    if (crlf) read = [read stringByReplacingOccurrencesOfString:@"\n" withString:@"\r\n"];
    text = read;
    return text;
}

/* The line breaks of the control */
- (WCHAR *)wideForControl:(NSString *)string {
    NSString *plain = [string stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    return _cr_win32_wstring([plain stringByReplacingOccurrencesOfString:@"\n" withString:@"\r"]);
}

- (void)setString:(NSString *)string {
    CHARFORMATW format = [self formatForFont:textFont color:textColor];
    PARAFORMAT2 paragraph;
    memset(&paragraph, 0, sizeof(paragraph));
    paragraph.cbSize = sizeof(paragraph);
    paragraph.dwMask = PFM_ALIGNMENT;
    paragraph.wAlignment = PFA_LEFT;
    programmatic++;
    WCHAR *wide = [self wideForControl:string];
    CHARRANGE all = { 0, -1 };
    SendMessageW(hwnd, EM_EXSETSEL, 0, (LPARAM)&all);
    SendMessageW(hwnd, EM_REPLACESEL, FALSE, (LPARAM)L"");
    SendMessageW(hwnd, EM_SETCHARFORMAT, SCF_SELECTION, (LPARAM)&format);
    SendMessageW(hwnd, EM_SETPARAFORMAT, 0, (LPARAM)&paragraph);
    SendMessageW(hwnd, EM_REPLACESEL, FALSE, (LPARAM)wide);
    SendMessageW(hwnd, EM_EMPTYUNDOBUFFER, 0, 0);
    SendMessageW(hwnd, EM_LINESCROLL, 0, -(LPARAM)SendMessageW(hwnd, EM_GETFIRSTVISIBLELINE, 0, 0));
    programmatic--;
    free(wide);
    ownColours = nil;
    recoloured = NO;
    text = [string copy];
    crlf = [string rangeOfString:@"\r\n"].location != (NSUInteger)NSNotFound;
    pendingScroll = CR_NO_SCROLL;
}

- (void)append:(NSString *)string attributes:(NSDictionary *)attributes {
    if (!string.length) return;
    NSString *before = [self string];
    LONG length = [self length];
    CHARRANGE selection;
    SendMessageW(hwnd, EM_EXGETSEL, 0, (LPARAM)&selection);
    BOOL atEnd = selection.cpMin >= length && selection.cpMax >= length;
    LONG top = [self positionOf:0].y;
    BOOL shown = (GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_VISIBLE) != 0;

    NSFont *typeface = attributes[NSFontAttributeName];
    NSColor *color = attributes[NSForegroundColorAttributeName];
    CHARFORMATW format = [self formatForFont:typeface ?: textFont color:color ?: textColor];
    NSParagraphStyle *style = attributes[NSParagraphStyleAttributeName];
    PARAFORMAT2 paragraph;
    memset(&paragraph, 0, sizeof(paragraph));
    paragraph.cbSize = sizeof(paragraph);
    paragraph.dwMask = PFM_ALIGNMENT;
    paragraph.wAlignment = style.alignment == NSTextAlignmentCenter ? PFA_CENTER
                           : style.alignment == NSTextAlignmentRight ? PFA_RIGHT : PFA_LEFT;

    programmatic++;
    /* (WM_SETREDRAW would show a control which is hidden) */
    if (shown) SendMessageW(hwnd, WM_SETREDRAW, FALSE, 0);
    CHARRANGE end = { length, length };
    SendMessageW(hwnd, EM_EXSETSEL, 0, (LPARAM)&end);
    SendMessageW(hwnd, EM_SETCHARFORMAT, SCF_SELECTION, (LPARAM)&format);
    /* a paragraph has the style of its first character */
    if (!length || [before hasSuffix:@"\n"]) SendMessageW(hwnd, EM_SETPARAFORMAT, 0, (LPARAM)&paragraph);
    WCHAR *wide = [self wideForControl:string];
    SendMessageW(hwnd, EM_REPLACESEL, FALSE, (LPARAM)wide);
    free(wide);
    if (color) [self remember:color from:length to:[self length]];
    if (!atEnd) SendMessageW(hwnd, EM_EXSETSEL, 0, (LPARAM)&selection);
    /* to the pixel: the first line which shows may be cut */
    [self scrollBy:[self positionOf:0].y - top];
    if (shown) {
        SendMessageW(hwnd, WM_SETREDRAW, TRUE, 0);
        InvalidateRect(hwnd, NULL, TRUE);
    }
    programmatic--;
    text = [before stringByAppendingString:string];
    if ([string rangeOfString:@"\r\n"].location != (NSUInteger)NSNotFound) crlf = YES;
}

/* Lines which are appended in one colour are one part */
- (void)remember:(NSColor *)color from:(LONG)from to:(LONG)to {
    _CRWin32TextColour *last = ownColours.lastObject;
    if (last && last->color == color && last->range.cpMax == from) {
        last->range.cpMax = to;
        return;
    }
    _CRWin32TextColour *part = [[_CRWin32TextColour alloc] init];
    part->range = (CHARRANGE){ from, to };
    part->color = color;
    if (!ownColours) ownColours = [NSMutableArray array];
    [ownColours addObject:part];
}

/* The control has the colours as numbers: it is told them again when the theme, and with it the colours of the system
   (NSColor.textColor), have changed */
- (void)themeChanged {
    [self apply];
    recoloured = YES;
    [self recolour];
}

/* The document of the control, for what it has no message for. The caller releases it. NULL: there is none. */
- (ITextDocument *)textDocument {
    static const IID documentID = { 0x8CC497C0, 0xA1DF, 0x11CE, { 0x80, 0x98, 0x00, 0xAA, 0x00, 0x47, 0xBE, 0x5D } };
    IUnknown *ole = NULL;
    void *document = NULL;
    if (!SendMessageW(hwnd, EM_GETOLEINTERFACE, 0, (LPARAM)&ole) || !ole) return NULL;
    if (FAILED(ole->lpVtbl->QueryInterface(ole, &documentID, &document))) document = NULL;
    ole->lpVtbl->Release(ole);
    return document;
}

/* All the text gets its colours */
- (void)recolour {
    [self withoutUndoStep:^{ [self tellColours]; }];
}

/* A change of the format is an undo step for the control, and what was undone could not be redone any more: it does not
   record what `change` does. Not to be nested. */
- (void)withoutUndoStep:(void (^)(void))change {
    ITextDocument *document = [self textDocument];
    if (document) document->lpVtbl->Undo(document, tomSuspend, NULL);
    change();
    if (document) {
        document->lpVtbl->Undo(document, tomResume, NULL);
        document->lpVtbl->Release(document);
    }
}

- (void)tellColours {
    CHARRANGE selection;
    SendMessageW(hwnd, EM_EXGETSEL, 0, (LPARAM)&selection);
    int first = (int)SendMessageW(hwnd, EM_GETFIRSTVISIBLELINE, 0, 0);
    [self formatAll:CFM_COLOR];
    programmatic++;
    for (_CRWin32TextColour *part in ownColours) {
        CHARFORMATW format = [self formatForFont:nil color:part->color];
        format.dwMask = CFM_COLOR;
        SendMessageW(hwnd, EM_EXSETSEL, 0, (LPARAM)&part->range);
        SendMessageW(hwnd, EM_SETCHARFORMAT, SCF_SELECTION, (LPARAM)&format);
    }
    if (ownColours) {
        SendMessageW(hwnd, EM_EXSETSEL, 0, (LPARAM)&selection);
        int now = (int)SendMessageW(hwnd, EM_GETFIRSTVISIBLELINE, 0, 0);
        if (now != first) SendMessageW(hwnd, EM_LINESCROLL, 0, first - now);
    }
    programmatic--;
}

/* All the text takes one of the two, keeping the other */
- (void)formatAll:(DWORD)mask {
    CHARFORMATW format = [self formatForFont:textFont color:textColor];
    format.dwMask = mask;
    programmatic++;
    SendMessageW(hwnd, EM_SETCHARFORMAT, SCF_ALL, (LPARAM)&format);
    programmatic--;
}

/* Where the control has the character, in pixels of its client area */
- (POINTL)positionOf:(LONG)cp {
    POINTL p = { 0, 0 };
    SendMessageW(hwnd, EM_POSFROMCHAR, (WPARAM)&p, cp);
    return p;
}

/* The height of the last line in pixels: that of the line before it as the control has it, else what the font has */
- (double)lineHeight {
    int last = (int)SendMessageW(hwnd, EM_GETLINECOUNT, 0, 0) - 1;
    if (last > 0) {
        LONG pitch = [self positionOf:(LONG)SendMessageW(hwnd, EM_LINEINDEX, (WPARAM)last, 0)].y -
                      [self positionOf:(LONG)SendMessageW(hwnd, EM_LINEINDEX, (WPARAM)(last - 1), 0)].y;
        if (pitch > 0) return pitch;
    }
    double line, ascent;
    fontSize = textFont ? textFont.pointSize : 12;
    _cr_win32_font_metrics(self, &line, &ascent);
    return line * (fontScale > 0 ? fontScale : 1);
}

/* In pixels: how far the text is scrolled, and how tall all of it is */
- (void)metricsOffset:(double *)offset height:(double *)tall {
    RECT frame;
    SendMessageW(hwnd, EM_GETRECT, 0, (LPARAM)&frame);
    LONG length = [self length];
    POINTL start = [self positionOf:0], end = [self positionOf:length];
    double scale = fontScale > 0 ? fontScale : 1;
    *offset = frame.top - start.y;
    *tall = end.y - start.y + [self lineHeight] + 2 * insetHeight * scale;
}

- (BOOL)hasRoom {
    RECT client;
    return hwnd && width > 0 && height > 0 && GetClientRect(hwnd, &client) && client.right > 20 && client.bottom > 10;
}

/* Scrolls by so many pixels, down when positive. EM_LINESCROLL has whole lines only, and the control may refuse a line of
   which only a part is left to scroll. The position in pixels is set instead; where the text went is asked of the
   control. */
- (void)scrollBy:(double)distance {
    for (int i = 0; i < 3 && fabs(distance) >= 1; i++) {
        LONG before = [self positionOf:0].y;
        POINT at = { 0, 0 };
        SendMessageW(hwnd, EM_GETSCROLLPOS, 0, (LPARAM)&at);
        /* positions have 16 bits: those of a taller text may be scaled down to them */
        double scaled = before < -0xffff && at.y > 0 ? at.y / -(double)before : 1;
        at.y += (LONG)lround(distance * scaled);
        if (at.y < 0) at.y = 0;
        SendMessageW(hwnd, EM_SETSCROLLPOS, 0, (LPARAM)&at);
        LONG moved = before - [self positionOf:0].y;
        if (!moved) {
            double lines = distance / [self lineHeight];
            if (fabs(lines) < 0.25) return;
            SendMessageW(hwnd, EM_LINESCROLL, 0, (LPARAM)(lines > 0 ? ceil(lines) : floor(lines)));
            moved = before - [self positionOf:0].y;
            if (!moved) return;
        }
        distance -= moved;
    }
}

/* The control may stop before the end (it can keep a whole line at the top, or not know the height of new text yet): goes
   on until all of the last line shows */
- (void)scrollRestOfEnd {
    RECT client;
    GetClientRect(hwnd, &client);
    double line = [self lineHeight];
    double rest = [self positionOf:[self length]].y + line - client.bottom;
    /* (a last line in another font may be a little lower than the one before it) */
    if (rest > line / 4) [self scrollBy:rest];
}

- (void)scrollTo:(NSInteger)offset {
    if (![self hasRoom]) {
        pendingScroll = offset;
        return;
    }
    pendingScroll = CR_NO_SCROLL;
    if (offset < 0) {
        SendMessageW(hwnd, WM_VSCROLL, SB_BOTTOM, 0);
        [self scrollRestOfEnd];
        return;
    }
    LONG cp = _cr_cp_of([self string], (NSUInteger)offset);
    RECT client;
    GetClientRect(hwnd, &client);
    double line = [self lineHeight];
    LONG at = [self positionOf:cp].y;
    if (at >= 0 && at + line <= client.bottom) return;
    RECT frame;
    SendMessageW(hwnd, EM_GETRECT, 0, (LPARAM)&frame);
    /* from below, the line becomes the last one which shows, else the first one */
    [self scrollBy:at > 0 ? at + line - frame.bottom : at - frame.top];
}

- (void)layoutText {
    double scale = fontScale > 0 ? fontScale : 1;
    LONG side = (LONG)((CR_LINE_PADDING + insetWidth) * scale + 0.5);
    SendMessageW(hwnd, EM_SETMARGINS, EC_LEFTMARGIN | EC_RIGHTMARGIN, MAKELPARAM(side, side));
    if (insetHeight > 0) {
        RECT r;
        GetClientRect(hwnd, &r);
        LONG top = (LONG)(insetHeight * scale + 0.5);
        r.left += side;
        r.right -= side;
        r.top += top;
        r.bottom -= top;
        SendMessageW(hwnd, EM_SETRECT, 0, (LPARAM)&r);
    }
}

/* The colours, the zoom and the rest which the control is told */
- (void)apply {
    CRThemeRGB bg = _crb_theme()->windowBackground;
    CGFloat r = bg.r, g = bg.g, b = bg.b, a = 1;
    if (backColor) [backColor getRed:&r green:&g blue:&b alpha:&a];
    SendMessageW(hwnd, EM_SETBKGNDCOLOR, 0, RGB((int)(r * 255 + 0.5), (int)(g * 255 + 0.5), (int)(b * 255 + 0.5)));
    SendMessageW(hwnd, EM_SETREADONLY, !editable, 0);
}

/* The control takes the sizes of its fonts for the dpi of the system; the window may have another */
- (void)fontChanged {
    UINT dpi = GetDpiForSystem();
    UINT wanted = (UINT)(fontScale * 96 + 0.5);
    if (wanted == dpi) SendMessageW(hwnd, EM_SETZOOM, 0, 0);
    else SendMessageW(hwnd, EM_SETZOOM, wanted, dpi);
    [self layoutText];
}

- (void)syncNativeAtScale:(double)scale x:(int)px y:(int)py shown:(BOOL)shown {
    [super syncNativeAtScale:scale x:px y:py shown:shown];
    if (!hwnd || !_cr_win32_view_window(self)) return;
    RECT client;
    GetClientRect(hwnd, &client);
    if (client.right != sizedWidth || client.bottom != sizedHeight) {
        sizedWidth = client.right;
        sizedHeight = client.bottom;
        [self layoutText];
    }
    if (pendingScroll != CR_NO_SCROLL) [self scrollTo:pendingScroll];
}

- (BOOL)scrollsItselfWithScroller:(BOOL)allowed {
    if (scroller != allowed) {
        scroller = allowed;
        ShowScrollBar(hwnd, SB_VERT, allowed);
    }
    return YES;
}

/* A wheel over the control which it did not take */
- (BOOL)wheelByX:(double)dx y:(double)dy {
    (void)dx;
    int first = (int)SendMessageW(hwnd, EM_GETFIRSTVISIBLELINE, 0, 0);
    SendMessageW(hwnd, EM_LINESCROLL, 0, (LPARAM)(dy * 3));
    return (int)SendMessageW(hwnd, EM_GETFIRSTVISIBLELINE, 0, 0) != first;
}

- (BOOL)isTabStop {
    return hwnd && enabled && selectable;
}

- (void)command:(unsigned)code {
    if (code == EN_CHANGE && !programmatic) {
        text = nil;
        ownColours = nil; /* (where they are now is not known) */
    }
}

- (void)paste {
    if (editable) SendMessageW(hwnd, EM_PASTESPECIAL, CF_UNICODETEXT, 0);
}

- (BOOL)canPerform:(const char *)name {
    CHARRANGE selection;
    SendMessageW(hwnd, EM_EXGETSEL, 0, (LPARAM)&selection);
    BOOL some = selection.cpMin != selection.cpMax;
    if (strcmp(name, "cut:") == 0 || strcmp(name, "delete:") == 0) return editable && some;
    if (strcmp(name, "copy:") == 0) return some;
    if (strcmp(name, "paste:") == 0) return editable && IsClipboardFormatAvailable(CF_UNICODETEXT);
    if (strcmp(name, "selectAll:") == 0) return selectable && [self length] > 0;
    if (strcmp(name, "undo:") == 0) return editable && SendMessageW(hwnd, EM_CANUNDO, 0, 0) != 0;
    if (strcmp(name, "redo:") == 0) return editable && SendMessageW(hwnd, EM_CANREDO, 0, 0) != 0;
    return NO;
}

- (void)perform:(const char *)name {
    if (![self canPerform:name]) return;
    if (strcmp(name, "cut:") == 0) SendMessageW(hwnd, WM_CUT, 0, 0);
    else if (strcmp(name, "copy:") == 0) SendMessageW(hwnd, WM_COPY, 0, 0);
    else if (strcmp(name, "paste:") == 0) [self paste];
    else if (strcmp(name, "selectAll:") == 0) {
        CHARRANGE all = { 0, -1 };
        SendMessageW(hwnd, EM_EXSETSEL, 0, (LPARAM)&all);
    } else if (strcmp(name, "delete:") == 0) SendMessageW(hwnd, EM_REPLACESEL, TRUE, (LPARAM)L"");
    else if (strcmp(name, "undo:") == 0) [self undoOrRedo:EM_UNDO];
    else if (strcmp(name, "redo:") == 0) [self undoOrRedo:EM_REDO];
}

- (void)undoOrRedo:(UINT)message {
    SendMessageW(hwnd, message, 0, 0);
    if (recoloured) [self recolour]; /* a text which comes back has the colour of the theme it was deleted in */
}

- (void)contextMenuAt:(LPARAM)lparam {
    POINT p = { (short)LOWORD(lparam), (short)HIWORD(lparam) };
    if (lparam == -1) { /* from the keyboard */
        p.x = p.y = 0;
        ClientToScreen(hwnd, &p);
    }
    static const char *const actions[] = { "cut:", "copy:", "paste:", "selectAll:" };
    /* "&" is before the access key */
    NSArray<NSString *> *titles = @[ _CRLocalized(@"Cu&t"), _CRLocalized(@"&Copy"), _CRLocalized(@"&Paste"),
                                     _CRLocalized(@"Select &All") ];
    CR_ACTCTX_SCOPE;
    HMENU menu = CreatePopupMenu();
    for (unsigned i = 0; i < sizeof(actions) / sizeof(actions[0]); i++) {
        WCHAR *title = _cr_win32_wstring(titles[i]);
        AppendMenuW(menu, MF_STRING | ([self canPerform:actions[i]] ? 0 : MF_GRAYED), i + 1, title);
        free(title);
    }
    SetFocus(hwnd);
    int chosen = (int)TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, p.x, p.y, 0, hwnd, NULL);
    DestroyMenu(menu);
    if (chosen > 0) [self perform:actions[chosen - 1]];
}

- (BOOL)nativeKey:(WPARAM)key {
    BOOL control = GetKeyState(VK_CONTROL) < 0 && GetKeyState(VK_MENU) >= 0, shift = GetKeyState(VK_SHIFT) < 0;
    if (key == VK_ESCAPE) return YES; /* a rich edit would tell its parent to close */
    if ((control && key == 'V') || (shift && !control && key == VK_INSERT)) {
        [self paste];
        return YES;
    }
    if (!control) return NO;
    /* the control's formatting keys */
    return key == 'E' || key == 'R' || key == 'L' || key == 'J' || key == '1' || key == '2' || key == '5' ||
           (shift && (key == 'A' || key == VK_OEM_PLUS)) || key == VK_OEM_PLUS;
}

- (BOOL)nativeMessage:(UINT)message wparam:(WPARAM)wparam lparam:(LPARAM)lparam result:(LRESULT *)result {
    *result = 0;
    switch (message) {
        case WM_SETFONT: /* it would give all the text one font */
            return YES;
        case WM_KEYDOWN:
            /* as in AppKit, Tab and Return type in a text which can be edited: the window does not get them */
            if (editable && (wparam == VK_TAB || wparam == VK_RETURN) && GetKeyState(VK_CONTROL) >= 0 &&
                GetKeyState(VK_MENU) >= 0 && !(wparam == VK_TAB && GetKeyState(VK_SHIFT) < 0)) {
                *result = DefSubclassProc(hwnd, message, wparam, lparam);
                return YES;
            }
            return NO;
        case WM_CHAR:
            return wparam == 0x1b || (!editable && (wparam == '\t' || wparam == '\r'));
        case WM_PASTE:
            [self paste];
            return YES;
        case WM_CONTEXTMENU:
            if (!_cr_win32_show_text_menu(self, hwnd, lparam)) [self contextMenuAt:lparam];
            return YES;
        case WM_LBUTTONDOWN:
        case WM_LBUTTONDBLCLK:
            return !selectable;
        case WM_SIZE:
            *result = DefSubclassProc(hwnd, message, wparam, lparam);
            if (insetHeight > 0) [self layoutText];
            return YES;
        default:
            return NO;
    }
}

- (void)setFindText:(NSString *)string {
    WCHAR *wide = _cr_win32_wstring(string);
    if (wide) {
        wcsncpy(g_findWhat, wide, sizeof(g_findWhat) / sizeof(WCHAR) - 1);
        g_findWhat[sizeof(g_findWhat) / sizeof(WCHAR) - 1] = 0;
    }
    free(wide);
}

/* The next occurrence of the find panel's text from the selection, wrapping around; case only when asked for */
- (void)findNext:(BOOL)down matchCase:(BOOL)matchCase {
    if (!g_findWhat[0]) return;
    CHARRANGE selection;
    SendMessageW(hwnd, EM_EXGETSEL, 0, (LPARAM)&selection);
    WPARAM flags = (down ? FR_DOWN : 0) | (matchCase ? FR_MATCHCASE : 0);
    FINDTEXTEXW find;
    memset(&find, 0, sizeof(find));
    find.lpstrText = g_findWhat;
    find.chrg.cpMin = down ? selection.cpMax : selection.cpMin;
    find.chrg.cpMax = down ? -1 : 0;
    LRESULT at = SendMessageW(hwnd, EM_FINDTEXTEXW, flags, (LPARAM)&find);
    if (at < 0) {
        find.chrg.cpMin = down ? 0 : [self length];
        find.chrg.cpMax = down ? -1 : 0;
        at = SendMessageW(hwnd, EM_FINDTEXTEXW, flags, (LPARAM)&find);
    }
    if (at < 0) {
        MessageBeep(MB_OK);
        return;
    }
    SendMessageW(hwnd, EM_EXSETSEL, 0, (LPARAM)&find.chrgText);
    [self scrollTo:(NSInteger)_cr_offset_of([self string], find.chrgText.cpMin)];
}

@end

static _CRWin32Text *_cr_text(CRViewPeer peer) {
    _CRWin32View *v = peer ? _cr_win32_view(peer) : nil;
    return [v isKindOfClass:[_CRWin32Text class]] ? (_CRWin32Text *)v : nil;
}

CRViewPeer _crb_text_view_create(void) {
    static HMODULE richEdit;
    if (!richEdit) richEdit = LoadLibraryW(L"msftedit.dll");
    _CRWin32Text *t = [[_CRWin32Text alloc] init];
    t->editable = t->selectable = t->scroller = YES;
    t->editsText = YES;
    t->text = @"";
    t->pendingScroll = CR_NO_SCROLL;
    _cr_win32_native_create(t, MSFTEDIT_CLASS, ES_MULTILINE | ES_AUTOVSCROLL | ES_NOHIDESEL | WS_VSCROLL | WS_TABSTOP,
                            0);
    SendMessageW(t->hwnd, EM_EXLIMITTEXT, 0, 0x7ffffffe);
    SendMessageW(t->hwnd, EM_SETTARGETDEVICE, 0, 0); /* wraps at the window */
    SendMessageW(t->hwnd, EM_SETUNDOLIMIT, 0, 0);
    SendMessageW(t->hwnd, EM_SETEVENTMASK, 0, ENM_CHANGE);
    return (CRViewPeer)CFBridgingRetain(t);
}

NSString *_crb_text_view_string(CRViewPeer peer) {
    return [_cr_text(peer) string] ?: @"";
}

void _crb_text_view_set_string(CRViewPeer peer, NSString *string) {
    [_cr_text(peer) setString:string ?: @""];
}

void _crb_text_view_append(CRViewPeer peer, NSString *string, NSDictionary *attributes) {
    [_cr_text(peer) append:string attributes:attributes];
}

void _crb_text_view_set_editable(CRViewPeer peer, BOOL editable) {
    _CRWin32Text *t = _cr_text(peer);
    if (!t) return;
    t->editable = editable;
    [t apply];
}

void _crb_text_view_scroll_to(CRViewPeer peer, NSInteger offset) {
    [_cr_text(peer) scrollTo:offset];
}

void _crb_text_view_set_font(CRViewPeer peer, NSFont *font) {
    _CRWin32Text *t = _cr_text(peer);
    if (!t) return;
    t->textFont = font;
    [t withoutUndoStep:^{ [t formatAll:CFM_FACE | CFM_SIZE | CFM_BOLD | CFM_ITALIC | CFM_CHARSET]; }];
}

void _crb_text_view_set_text_color(CRViewPeer peer, NSColor *color) {
    _CRWin32Text *t = _cr_text(peer);
    if (!t) return;
    t->textColor = color;
    t->ownColours = nil;
    [t withoutUndoStep:^{ [t formatAll:CFM_COLOR]; }];
}

void _crb_text_view_set_background(CRViewPeer peer, NSColor *color) {
    _CRWin32Text *t = _cr_text(peer);
    if (!t) return;
    t->backColor = color;
    [t apply];
}

void _crb_text_view_set_inset(CRViewPeer peer, CGFloat width, CGFloat height) {
    _CRWin32Text *t = _cr_text(peer);
    if (!t) return;
    t->insetWidth = width;
    t->insetHeight = height;
    [t layoutText];
}

void _crb_text_view_set_options(CRViewPeer peer, BOOL selectable, BOOL allowsUndo, BOOL findable) {
    _CRWin32Text *t = _cr_text(peer);
    if (!t) return;
    t->selectable = selectable;
    t->findable = findable;
    if (t->allowsUndo != allowsUndo) {
        t->allowsUndo = allowsUndo;
        SendMessageW(t->hwnd, EM_SETUNDOLIMIT, allowsUndo ? CR_UNDO_STEPS : 0, 0);
    }
}

BOOL _crb_text_view_selection(CRViewPeer peer, NSRange *range) {
    _CRWin32Text *t = _cr_text(peer);
    if (!t) return NO;
    CHARRANGE selection;
    SendMessageW(t->hwnd, EM_EXGETSEL, 0, (LPARAM)&selection);
    NSString *string = [t string];
    NSUInteger from = _cr_offset_of(string, selection.cpMin);
    *range = NSMakeRange(from, _cr_offset_of(string, selection.cpMax) - from);
    return YES;
}

void _crb_text_view_set_selection(CRViewPeer peer, NSRange range) {
    _CRWin32Text *t = _cr_text(peer);
    if (!t) return;
    NSString *string = [t string];
    NSUInteger end = range.location + range.length;
    if (end < range.location) end = NSUIntegerMax; /* overflow: to the end */
    CHARRANGE selection = { _cr_cp_of(string, range.location), _cr_cp_of(string, end) };
    int first = (int)SendMessageW(t->hwnd, EM_GETFIRSTVISIBLELINE, 0, 0);
    SendMessageW(t->hwnd, EM_EXSETSEL, 0, (LPARAM)&selection);
    /* selecting does not scroll */
    int now = (int)SendMessageW(t->hwnd, EM_GETFIRSTVISIBLELINE, 0, 0);
    if (now != first) SendMessageW(t->hwnd, EM_LINESCROLL, 0, first - now);
}

BOOL _crb_text_view_visible_rect(CRViewPeer peer, NSRect *visible, CGFloat *contentHeight) {
    _CRWin32Text *t = _cr_text(peer);
    if (!t || !t->scrolledContent || ![t hasRoom]) return NO;
    double offset, tall, scale = t->fontScale > 0 ? t->fontScale : 1;
    [t metricsOffset:&offset height:&tall];
    CGFloat height = t->height, document = ceil(tall / scale), at = floor(offset / scale);
    if (document <= height) {
        document = height;
        at = 0;
    } else if (at + height >= document - [t lineHeight] / scale / 2) {
        at = document - height; /* at the end, whatever the roundings */
    }
    *visible = NSMakeRect(0, at > 0 ? at : 0, t->width, height);
    *contentHeight = document;
    return YES;
}

/* --- The Edit menu --- */

BOOL _cr_win32_is_text_view(_CRWin32View *peer) {
    return [peer isKindOfClass:[_CRWin32Text class]];
}

BOOL _cr_win32_text_view_validate(_CRWin32View *peer, SEL action) {
    return [(_CRWin32Text *)peer canPerform:sel_getName(action)];
}

void _cr_win32_text_view_perform(_CRWin32View *peer, SEL action) {
    [(_CRWin32Text *)peer perform:sel_getName(action)];
}

@implementation NSTextView (CRWin32Actions)

- (void)undo:(id)sender {
    (void)sender;
    _crb_edit_perform(_peer, @selector(undo:));
}

- (void)redo:(id)sender {
    (void)sender;
    _crb_edit_perform(_peer, @selector(redo:));
}

/* The sender's tag says which of NSFindPanelAction's */
- (void)performFindPanelAction:(id)sender {
    _CRWin32Text *t = _cr_text(_peer);
    if (!t || !t->findable) return;
    NSInteger tag = [sender respondsToSelector:@selector(tag)] ? [(NSMenuItem *)sender tag] : 1;
    g_findTarget = t;
    if (tag == 7) { /* use the selection */
        NSRange range;
        if (_crb_text_view_selection(_peer, &range) && range.length) {
            [t setFindText:[[t string] substringWithRange:range]];
        }
    } else if ((tag == 2 || tag == 3) && g_findWhat[0]) {
        [t findNext:tag == 2 matchCase:NO];
    } else {
        _cr_find_show(t);
    }
}

@end

#endif /* _WIN32 */
