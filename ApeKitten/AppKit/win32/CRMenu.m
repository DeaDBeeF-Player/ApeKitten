/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Menus on Windows (backend/_crb_menu.h): HMENUs built from the model (_CRMenus.h), as a window's menu bar or as a
 * context menu. A popup is filled again each time it opens, so that validation, check marks and titles follow what the
 * targets say then. The keys of the items are handled by the shared code (matched literally: Control is Ctrl, Command is the Windows key); a menu only names them.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../../Foundation/_CRLocalization.h"
#import "../_CRMenus.h"
#import "../backend/_crb_menu.h"
#include <stdlib.h>
#include <wchar.h>

#define CR_FIRST_COMMAND 0x100
#define CR_LAST_COMMAND 0xEFFF /* from 0xF000 on: the commands of the system menu */

/* A popup (or the bar) and the menu it shows */
@interface _CRWin32MenuPopup : NSObject {
@public
    HMENU handle;
    NSMenu *menu;
    NSMutableArray<NSNumber *> *commands;                 /* of its own items */
    NSMutableArray<_CRWin32MenuPopup *> *submenus;
}
@end

@implementation _CRWin32MenuPopup
- (instancetype)init {
    self = [super init];
    if (self) {
        commands = [NSMutableArray array];
        submenus = [NSMutableArray array];
    }
    return self;
}
@end

/* A menu bar or a context menu */
@interface _CRWin32Menu : NSObject {
@public
    _CRWin32MenuPopup *top;
    BOOL bar;
    NSView *contextView; /* that of a context menu, nil for a bar */
    NSMutableDictionary<NSNumber *, NSMenuItem *> *items; /* by command */
    unsigned next;
}
@end

@implementation _CRWin32Menu
- (instancetype)init {
    self = [super init];
    if (self) {
        items = [NSMutableDictionary dictionary];
        next = CR_FIRST_COMMAND;
    }
    return self;
}
- (void)dealloc {
    if (top && top->handle) DestroyMenu(top->handle); /* with its submenus (a bar in a window is taken out before) */
}
@end

/* The context menu which is open */
static _CRWin32Menu *g_popup;

/* The text of an item, which Windows shows as the title is: "&" marks an access key, so it is doubled; a tab starts the
   shortcut text and a line break is drawn as a box, so they are spaces (the key follows a tab) */
static WCHAR *_cr_menu_text(NSString *title, NSString *accelerator) {
    NSString *text = [title ?: @"" stringByReplacingOccurrencesOfString:@"&" withString:@"&&"];
    for (NSString *control in @[ @"\t", @"\r", @"\n" ]) {
        text = [text stringByReplacingOccurrencesOfString:control withString:@" "];
    }
    if (accelerator) text = [NSString stringWithFormat:@"%@\t%@", text, accelerator];
    return _cr_win32_wstring(text);
}

static NSString *_cr_menu_accelerator(NSMenuItem *item) {
    CRKey key;
    NSEventModifierFlags flags;
    if (!_CRMenuItemKey(item, &key, &flags)) return nil;
    NSString *name = nil;
    switch (key) {
        /* The names as they are printed on the keyboards of the language */
        case CRKeyReturn: case CRKeyKeypadEnter: name = _CRLocalizedContext("key", @"Enter"); break;
        case CRKeyEscape: name = _CRLocalizedContext("key", @"Esc"); break;
        case CRKeyTab: name = _CRLocalizedContext("key", @"Tab"); break;
        case CRKeyBackspace: name = _CRLocalizedContext("key", @"Backspace"); break;
        case CRKeyDelete: name = _CRLocalizedContext("key", @"Del"); break;
        case CRKeyUp: name = _CRLocalizedContext("key", @"Up"); break;
        case CRKeyDown: name = _CRLocalizedContext("key", @"Down"); break;
        case CRKeyLeft: name = _CRLocalizedContext("key", @"Left"); break;
        case CRKeyRight: name = _CRLocalizedContext("key", @"Right"); break;
        case CRKeyHome: name = _CRLocalizedContext("key", @"Home"); break;
        case CRKeyEnd: name = _CRLocalizedContext("key", @"End"); break;
        case CRKeyPageUp: name = _CRLocalizedContext("key", @"PgUp"); break;
        case CRKeyPageDown: name = _CRLocalizedContext("key", @"PgDn"); break;
        case ' ': name = _CRLocalizedContext("key", @"Space"); break;
        default:
            if (key >= CRKeyF1 && key <= CRKeyF35) {
                name = [NSString stringWithFormat:@"F%d", (int)(key - CRKeyF1) + 1];
            } else {
                name = item.keyEquivalent.uppercaseString;
            }
    }
    NSMutableString *out = [NSMutableString string];
    if (flags & NSEventModifierFlagCommand) [out appendFormat:@"%@+", _CRLocalizedContext("key", @"Win")];
    if (flags & NSEventModifierFlagControl) [out appendFormat:@"%@+", _CRLocalizedContext("key", @"Ctrl")];
    if (flags & NSEventModifierFlagOption) [out appendFormat:@"%@+", _CRLocalizedContext("key", @"Alt")];
    if (flags & NSEventModifierFlagShift) [out appendFormat:@"%@+", _CRLocalizedContext("key", @"Shift")];
    [out appendString:name];
    return out;
}

/* Lets go of the commands of a popup and of those under it */
static void _cr_menu_forget(_CRWin32Menu *m, _CRWin32MenuPopup *popup) {
    for (NSNumber *command in popup->commands) [m->items removeObjectForKey:command];
    for (_CRWin32MenuPopup *sub in popup->submenus) _cr_menu_forget(m, sub);
    [popup->commands removeAllObjects];
    [popup->submenus removeAllObjects];
}

static void _cr_menu_fill(_CRWin32Menu *m, _CRWin32MenuPopup *popup) {
    NSMenu *menu = popup->menu;
    BOOL isBar = m->bar && popup == m->top;
    _CRMenuEnumerate(menu, ^(NSMenuItem *item, BOOL startsGroup) {
        if (startsGroup && !isBar) AppendMenuW(popup->handle, MF_SEPARATOR, 0, NULL);
        if (item.submenu) {
            _CRWin32MenuPopup *sub = [[_CRWin32MenuPopup alloc] init];
            sub->handle = CreatePopupMenu();
            sub->menu = item.submenu;
            [popup->submenus addObject:sub];
            _cr_menu_fill(m, sub);
            WCHAR *text = _cr_menu_text(_CRMenuSubmenuTitle(menu, item), nil);
            UINT flags = MF_POPUP | MF_STRING | (item.isEnabled ? 0 : MF_GRAYED);
            AppendMenuW(popup->handle, flags, (UINT_PTR)sub->handle, text);
            free(text);
            return;
        }
        _CRMenuItemValidate(item, m->contextView);
        unsigned command = m->next;
        m->next = command >= CR_LAST_COMMAND ? CR_FIRST_COMMAND : command + 1;
        m->items[@(command)] = item;
        [popup->commands addObject:@(command)];
        UINT flags = MF_STRING | (item.isEnabled ? 0 : MF_GRAYED) |
                     (item.state != NSControlStateValueOff ? MF_CHECKED : 0);
        WCHAR *text = _cr_menu_text(item.title, isBar ? nil : _cr_menu_accelerator(item));
        AppendMenuW(popup->handle, flags, command, text);
        free(text);
    });
}

static _CRWin32Menu *_cr_menu_create(NSMenu *menu, NSView *contextView, BOOL bar) {
    _CRWin32Menu *m = [[_CRWin32Menu alloc] init];
    m->bar = bar;
    m->contextView = contextView;
    m->top = [[_CRWin32MenuPopup alloc] init];
    m->top->menu = menu;
    m->top->handle = bar ? CreateMenu() : CreatePopupMenu();
    _CRMenuRefreshBegin(nil);
    _cr_menu_fill(m, m->top);
    _CRMenuRefreshEnd();
    return m;
}

id _cr_win32_menu_bar_create(NSMenu *menu) {
    if (!menu) return nil;
    return _cr_menu_create(menu, nil, YES);
}

HMENU _cr_win32_menu_handle(id bar) {
    _CRWin32Menu *m = bar;
    return m && GetMenuItemCount(m->top->handle) > 0 ? m->top->handle : NULL;
}

static _CRWin32MenuPopup *_cr_menu_find(_CRWin32MenuPopup *popup, HMENU handle) {
    if (popup->handle == handle) return popup;
    for (_CRWin32MenuPopup *sub in popup->submenus) {
        _CRWin32MenuPopup *found = _cr_menu_find(sub, handle);
        if (found) return found;
    }
    return nil;
}

static _CRWin32MenuPopup *_cr_menu_popup_of(_CRWin32Window *w, HMENU handle, _CRWin32Menu *__strong *menuOut) {
    _CRWin32Menu *m = g_popup;
    _CRWin32MenuPopup *popup = m ? _cr_menu_find(m->top, handle) : nil;
    if (!popup) {
        m = w ? w->menuBar : nil; /* (nil: the window of the status items) */
        popup = m ? _cr_menu_find(m->top, handle) : nil;
    }
    if (menuOut) *menuOut = m;
    return popup;
}

/* The menus whose delegates heard that they open, by handle, until they close: a menu bar which is replaced meanwhile does
   not know the handle any more */
static NSMutableDictionary<NSNumber *, NSMenu *> *g_openPopups;

static NSNumber *_cr_menu_key(HMENU handle) {
    return @((unsigned long long)(uintptr_t)handle);
}

void _cr_win32_menu_will_open(_CRWin32Window *w, HMENU handle) {
    _CRWin32Menu *m = nil;
    _CRWin32MenuPopup *popup = _cr_menu_popup_of(w, handle, &m);
    if (!popup) return;
    _CRMenuRefreshBegin(nil);
    _cr_menu_forget(m, popup);
    while (GetMenuItemCount(handle) > 0) DeleteMenu(handle, 0, MF_BYPOSITION); /* destroys the submenus */
    _cr_menu_fill(m, popup);
    _CRMenuRefreshEnd();
    /* (the delegate of a context menu itself hears of it from +popUpContextMenu:withEvent:forView:) */
    if (m == g_popup && popup == m->top) return;
    if (!g_openPopups) g_openPopups = [NSMutableDictionary dictionary];
    g_openPopups[_cr_menu_key(handle)] = popup->menu;
    _CRMenuWillOpen(popup->menu);
}

void _cr_win32_menu_did_close(HMENU handle) {
    NSNumber *key = _cr_menu_key(handle);
    NSMenu *menu = g_openPopups[key];
    if (!menu) return;
    [g_openPopups removeObjectForKey:key];
    _CRMenuDidClose(menu);
}

void _cr_win32_menu_window_destroyed(_CRWin32Window *w) {
    _CRWin32Menu *m = w->menuBar;
    if (!m) return;
    for (NSNumber *key in g_openPopups.allKeys) {
        HMENU handle = (HMENU)(uintptr_t)key.longLongValue;
        if (_cr_menu_find(m->top, handle)) _cr_win32_menu_did_close(handle);
    }
}

BOOL _cr_win32_menu_command(_CRWin32Window *w, unsigned command) {
    _CRWin32Menu *m = w->menuBar; /* kept while the action runs, which may replace the bar */
    NSMenuItem *item = m ? m->items[@(command)] : nil;
    if (!item) return NO;
    if (item.isEnabled) _CRMenuItemPerform(item, nil);
    return YES;
}

/* --- Context menus --- */

/* Opens the menu at a point of the screen, and sends the action of the item which was chosen */
static void _cr_menu_track(_CRWin32Menu *m, HWND owner, POINT point) {
    g_popup = m;
    unsigned command = (unsigned)TrackPopupMenuEx(m->top->handle, TPM_RETURNCMD | TPM_RIGHTBUTTON, point.x, point.y,
                                                  owner, NULL);
    g_popup = nil;
    _CRContextMenuDidClose(); /* (before the action, also when there is no view) */
    NSMenuItem *item = command ? m->items[@(command)] : nil;
    if (item && item.isEnabled) _CRMenuItemPerform(item, m->contextView);
}

void _crb_menu_popup(NSMenu *menu, NSView *view, const NSPoint *at) {
    CRViewPeer peer = [view _peer];
    _CRWin32Window *w = peer ? _cr_win32_view_window(_cr_win32_view(peer)) : nil;
    if (!menu || !w || !w->hwnd || g_popup || !IsWindowVisible(w->hwnd)) return;
    _cr_win32_window_layout_if_needed(w);
    _CRWin32View *v = _cr_win32_view(peer);
    int x, y;
    _cr_win32_view_origin(v, &x, &y);
    /* without a position: under the view */
    double px = x + (at ? at->x : 0);
    double py = y + (at ? (view.isFlipped ? at->y : v->height - at->y) : v->height);

    _CRWin32Menu *m = _cr_menu_create(menu, view, NO);
    if (GetMenuItemCount(m->top->handle) <= 0) return;
    double scale = _cr_win32_window_scale(w);
    POINT point = { (LONG)(px * scale + 0.5), (LONG)(py * scale + 0.5) };
    ClientToScreen(w->hwnd, &point);
    /* the menu takes the release of the button which opened it */
    w->pressActive = NO;
    w->pressView = nil;
    ReleaseCapture();
    _cr_menu_track(m, w->hwnd, point);
}

void _cr_win32_menu_popup_at(NSMenu *menu, HWND owner, POINT point) {
    if (!menu || g_popup) return;
    _CRContextMenuRun(menu, ^{
        _CRWin32Menu *m = _cr_menu_create(menu, nil, NO);
        if (GetMenuItemCount(m->top->handle) > 0) _cr_menu_track(m, owner, point);
    });
}

NSString *_crb_menu_program_name(void) {
    WCHAR path[MAX_PATH];
    DWORD length = GetModuleFileNameW(NULL, path, MAX_PATH);
    if (!length || length >= MAX_PATH) return nil;
    WCHAR *name = wcsrchr(path, L'\\');
    name = name ? name + 1 : path;
    WCHAR *dot = wcsrchr(name, L'.');
    if (dot) *dot = 0;
    char utf8[MAX_PATH * 3];
    if (!WideCharToMultiByte(CP_UTF8, 0, name, -1, utf8, sizeof(utf8), NULL, NULL)) return nil;
    return [NSString stringWithUTF8String:utf8];
}

#endif /* _WIN32 */
