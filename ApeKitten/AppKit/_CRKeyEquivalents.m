/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What a key press of a window does before the focused view gets it: the key equivalents of the main menu, the Escape
 * and Return buttons, and the local key monitors.
 */

#import "_CREvents.h"
#import "_CRExpansionToolTip.h"
#import "_CRMenuBarVisibility.h"
#import "_CRMenus.h"
#import "_CRModernMenuSearch.h"
#import "_CRWindow.h"
#import "../Foundation/_CRLocalization.h"
#import <objc/runtime.h>
#import <string.h>

/* --- Menu items --- */

@interface NSObject (CRMenuValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

void _CRMenuItemPerform(NSMenuItem *item, NSView *contextView) {
    if (contextView) _CRContextMenuDidClose();
    id target = item.target;
    SEL sel = item.action;
    if (!target && sel) {
        /* No target: whoever in the responder chain can do it */
        id receiver = _CRTargetForAction(sel, contextView);
        if (receiver) [NSApp sendAction:sel to:receiver from:item];
        return;
    }
    if (target && sel) {
        IMP imp = class_getMethodImplementation(object_getClass(target), sel);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, sel, item);
        }
    }
}

/* Key equivalents are matched literally against the keys held: Control is the Ctrl key, Option is Alt, Command is
   the Super (Windows) key. A program that wants Ctrl+W on these systems gives its item the Control mask. */
BOOL _CRMenuItemKey(NSMenuItem *item, CRKey *outKey, NSEventModifierFlags *outFlags) {
    NSString *k = item.keyEquivalent;
    if (k.length == 0) return NO;
    NSUInteger m = item.keyEquivalentModifierMask;
    unichar ch = [k characterAtIndex:0];
    CRKey key = CRKeyNone;
    switch (ch) {
        case '\r': key = CRKeyReturn; break;
        case 3: key = CRKeyKeypadEnter; break; /* NSEnterCharacter */
        case '\033': key = CRKeyEscape; break;
        case '\t':
        case 0x19: key = CRKeyTab; break; /* NSBackTabCharacter: what Shift+Tab types */
        case 0x08: /* NSBackspaceCharacter */
        case 0x7f: key = CRKeyBackspace; break;
        case 0xF700: key = CRKeyUp; break;
        case 0xF701: key = CRKeyDown; break;
        case 0xF702: key = CRKeyLeft; break;
        case 0xF703: key = CRKeyRight; break;
        case 0xF727: case 0xF746: key = CRKeyInsert; break;
        case 0xF728: key = CRKeyDelete; break;
        case 0xF729: key = CRKeyHome; break;
        case 0xF72B: key = CRKeyEnd; break;
        case 0xF72C: key = CRKeyPageUp; break;
        case 0xF72D: key = CRKeyPageDown; break;
        case NSMenuFunctionKey: key = CRKeyMenu; break;
        default:
            if (ch >= NSF1FunctionKey && ch <= NSF35FunctionKey) { key = CRKeyF1 + (ch - NSF1FunctionKey); break; }
            if (_crb_char_is_upper(ch)) { m |= NSEventModifierFlagShift; ch = (unichar)_crb_char_to_lower(ch); }
            key = ch;
            break;
    }
    if (!key) return NO;
    NSEventModifierFlags flags = m & (NSEventModifierFlagControl | NSEventModifierFlagOption |
                                      NSEventModifierFlagShift | NSEventModifierFlagCommand);
    *outKey = key;
    *outFlags = flags;
    return YES;
}

/* The menus which are being looked at, the inner one first */
typedef struct _CRMenuChain {
    __unsafe_unretained NSMenu *menu;
    const struct _CRMenuChain *outer;
} _CRMenuChain;

static BOOL _cr_menu_chain_has(const _CRMenuChain *chain, NSMenu *menu) {
    for (; chain; chain = chain->outer) {
        if (chain->menu == menu) return YES;
    }
    return NO;
}

/* A macOS feature with no counterpart here, sent up the responder chain and not answered by the program, or a submenu
   that has only such items (Services is empty), is left out of the menus. The item stays in its NSMenu, so the indexes
   programs use to insert items do not change. */
static BOOL _cr_menu_item_unavailable(NSMenuItem *item, const _CRMenuChain *outer) {
    if (item.submenu) {
        if (item.submenu == NSApp.servicesMenu && item.submenu.numberOfItems == 0) return YES;
        _CRMenuChain chain = { item.submenu, outer };
        BOOL anyItem = NO;
        for (NSMenuItem *sub in item.submenu.itemArray) {
            if (sub.isSeparatorItem || sub.isHidden) continue;
            if (sub.submenu && _cr_menu_chain_has(&chain, sub.submenu)) continue; /* a menu in itself */
            if (!_cr_menu_item_unavailable(sub, &chain)) return NO;
            anyItem = YES;
        }
        return anyItem;
    }
    if (item.target || !item.action) return NO;
    static const char *const macOnly[] = {
        "hide:", "hideOtherApplications:", "unhideAllApplications:", "arrangeInFront:", "pasteAsPlainText:",
        "showGuessPanel:", "checkSpelling:", "toggleContinuousSpellChecking:", "toggleGrammarChecking:",
        "toggleAutomaticSpellingCorrection:", "orderFrontSubstitutionsPanel:", "toggleSmartInsertDelete:",
        "toggleAutomaticQuoteSubstitution:", "toggleAutomaticDashSubstitution:", "toggleAutomaticLinkDetection:",
        "toggleAutomaticDataDetection:", "toggleAutomaticTextReplacement:", "uppercaseWord:", "lowercaseWord:",
        "capitalizeWord:", "startSpeaking:", "stopSpeaking:",
    };
    const char *name = sel_getName(item.action);
    for (size_t i = 0; i < sizeof(macOnly) / sizeof(macOnly[0]); i++) {
        if (strcmp(name, macOnly[i]) == 0) return [NSApp targetForAction:item.action] == nil;
    }
    return NO;
}

BOOL _CRMenuItemUnavailable(NSMenuItem *item) {
    return _cr_menu_item_unavailable(item, NULL);
}

/* AppKit asks the target of an item (or whoever answers its action) whether the item is available, and lets it
   change the item (the title "Hide Sidebar"/"Show Sidebar", the check mark) before the menu is shown */
void _CRMenuItemValidate(NSMenuItem *item, NSView *contextView) {
    if (!item.action || item.isSeparatorItem || item.submenu) return;
    id target = item.target ?: _CRTargetForAction(item.action, contextView);
    if (target && [target respondsToSelector:@selector(validateMenuItem:)]) {
        item.enabled = [target validateMenuItem:item] ? YES : NO;
    }
}

static NSMenuItem *_cr_find_key_item(NSMenu *menu, CRKey key, NSEventModifierFlags flags) {
    for (NSMenuItem *item in menu.itemArray) {
        if (_CRMenuItemUnavailable(item)) continue;
        if (item.submenu) {
            NSMenuItem *found = _cr_find_key_item(item.submenu, key, flags);
            if (found) return found;
            continue;
        }
        CRKey k; NSEventModifierFlags mods;
        if (!item.action || !_CRMenuItemKey(item, &k, &mods)) continue;
        if (_crb_key_to_lower(k) == _crb_key_to_lower(key) && mods == flags) return item;
    }
    return nil;
}

/* The key types a symbol, a digit or a letter without case (Thai, Georgian, ª): with Shift held it is another character
   than without, which tells already that Shift is held */
static BOOL _cr_key_is_symbol(CRKey key) {
    uint32_t c = CRKeyUnicode(key);
    if (c <= ' ' || c > 0xffff || (key & CRKeyAlternate)) return NO;
    unichar unit = (unichar)c;
    NSString *s = [NSString stringWithCharacters:&unit length:1];
    return [s.lowercaseString isEqualToString:s.uppercaseString];
}

/* The item for the key which the layout typed. "?" needs Shift on most layouts; the item has it with or without Shift
   in its mask, or it has the key without Shift ("/") and Shift in the mask. When the menu has more than one of them, the
   order is that of AppKit for Command: "?" with Shift, "/" with Shift, "?". (With Control or Option, AppKit does not
   run "?" with Shift at all; here it does, since Control is what Command is on a Mac.)
   keycode: of the hardware, 0 if not known. */
static NSMenuItem *_cr_find_typed_key_item(NSMenu *menu, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    NSMenuItem *item = _cr_find_key_item(menu, key, flags);
    if (item || !(flags & NSEventModifierFlagShift) || !_cr_key_is_symbol(key)) return item;
    CRKey plain = keycode ? _crb_key_without_shift(key, keycode) : key;
    /* (Shift alone with "/" is the one combination which AppKit leaves out) */
    if (plain != key && _cr_key_is_symbol(plain) && !(plain == '/' && flags == NSEventModifierFlagShift)) {
        item = _cr_find_key_item(menu, plain, flags);
    }
    return item ?: _cr_find_key_item(menu, key, flags & ~NSEventModifierFlagShift);
}

/* As in AppKit, a modal session leaves only the items which act on the modal window: those whose target (or, without
   one, whoever in the responder chain answers) is that window, its sheet, a view or controller in it or its delegate,
   or says that it works when modal (-worksWhenModal). The application's own items (Quit, Preferences, ...) wait. */
static BOOL _cr_item_works_in_modal_session(NSMenuItem *item) {
    NSWindow *modal = _CRModalWindow();
    if (!modal) return YES;
    id target = item.target ?: _CRTargetForAction(item.action, nil);
    if (!target) return NO;
    if ([target respondsToSelector:@selector(worksWhenModal)] && [(NSPanel *)target worksWhenModal]) return YES;
    if (target == modal.delegate) return YES;
    NSWindow *window = nil;
    if ([target isKindOfClass:[NSWindow class]]) window = target;
    else if ([target isKindOfClass:[NSView class]]) window = [(NSView *)target window];
    else if ([target isKindOfClass:[NSViewController class]] && [(NSViewController *)target isViewLoaded]) {
        window = [(NSViewController *)target view].window;
    } else if ([target isKindOfClass:[NSWindowController class]] && [(NSWindowController *)target isWindowLoaded]) {
        window = [(NSWindowController *)target window];
    }
    for (int depth = 0; window && depth < 16; depth++, window = window.sheetParent) {
        if (window == modal) return YES;
    }
    return NO;
}

/* `typed` is the key of the layout, `key` the one to look for shortcuts (_crb_shortcut_key): the same, unless the layout
   types another script. keycode: of the hardware, 0 if not known. nil: no item has it. */
static NSMenuItem *_cr_key_item(CRKey typed, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    NSMenu *main = NSApp.mainMenu;
    if (!main) return nil;
    NSEventModifierFlags want = flags & (NSEventModifierFlagControl | NSEventModifierFlagOption |
                                         NSEventModifierFlagShift | NSEventModifierFlagCommand);
    /* (as in AppKit an item may name Shift+Tab by either character: _CRMenuItemKey has one key for both) */
    if (key == CRKeyBackTab) typed = key = CRKeyTab;
    /* (the key by its place is the one without Shift: a comma there with Shift held is not the comma alone) */
    NSMenuItem *item = nil;
    if (key == typed) {
        item = _cr_find_typed_key_item(main, key, keycode, want);
    } else {
        /* A layout of another script: an item with its letter (ф) comes first. As in AppKit not with Command, which
           makes such a layout type the Latin letters. */
        if (!(want & NSEventModifierFlagCommand)) item = _cr_find_typed_key_item(main, typed, keycode, want);
        if (!item) item = _cr_find_key_item(main, key, want);
    }
    /* A Mac menu's Delete item has the Delete key (Backspace) for its key equivalent; on a keyboard with a Delete key
       of its own, that one deletes too, unless an item has it */
    if (!item && key == CRKeyDelete) item = _cr_find_key_item(main, CRKeyBackspace, want);
    return item;
}

/* nil also when the item is not available */
static NSMenuItem *_cr_available_key_item(CRKey typed, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    NSMenuItem *item = _cr_key_item(typed, key, keycode, flags);
    if (!item || !_cr_item_works_in_modal_session(item)) return nil;
    _CRMenuItemValidate(item, nil);
    return item.isEnabled ? item : nil;
}

/* NO: the window handles the key itself */
static BOOL _cr_perform_menu_key(CRKey typed, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    NSMenuItem *item = _cr_available_key_item(typed, key, keycode, flags);
    if (!item) return NO;
    _CRMenuItemPerform(item, nil);
    return YES;
}

static BOOL _cr_menu_contains(NSMenu *menu, NSMenu *wanted) {
    if (menu == wanted) return YES;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu && _cr_menu_contains(item.submenu, wanted)) return YES;
    }
    return NO;
}

/* An item of the main menu whose key equivalent is that of the search, Control+Shift+/, or the "?" which that is on many
   layouts, while there is a search to open. As on macOS the search has it then, and the item is as one without. */
static BOOL _cr_item_has_search_key(NSMenuItem *item) {
    const NSEventModifierFlags control = NSEventModifierFlagControl, shift = NSEventModifierFlagShift;
    CRKey key;
    NSEventModifierFlags flags;
    if (!_CRMenuItemKey(item, &key, &flags)) return NO;
    if (!(key == '?' && flags == control) && !((key == '?' || key == '/') && flags == (control | shift))) return NO;
    return _CRModernMenuHasSearch() && item.menu && _cr_menu_contains(NSApp.mainMenu, item.menu);
}

/* Is it the key of the search, and of no item which has another key equivalent (Control+/ where "/" needs Shift)? */
static BOOL _cr_key_opens_search(CRKey typed, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    if (!_CRModernMenuIsSearchKey(typed, keycode, flags)) return NO;
    NSMenuItem *item = _cr_key_item(typed, key, keycode, flags);
    return !item || _cr_item_has_search_key(item);
}

NSMenuItem *_CRMenuItemOfKeyEvent(NSEvent *event) {
    CRKey typed = event->_key;
    NSEventModifierFlags flags = event.modifierFlags;
    NSMenuItem *item = _cr_available_key_item(typed, _crb_shortcut_key(typed, event->_hardwareKeyCode, flags),
                                              event->_hardwareKeyCode, flags);
    return item && !_cr_item_has_search_key(item) ? item : nil;
}

BOOL _CRKeyEventOpensMenuSearch(NSEvent *event) {
    if (event.type != NSEventTypeKeyDown || event.isARepeat) return NO;
    CRKey typed = event->_key;
    NSEventModifierFlags flags = event.modifierFlags;
    return _cr_key_opens_search(typed, _crb_shortcut_key(typed, event->_hardwareKeyCode, flags), event->_hardwareKeyCode,
                                flags);
}

BOOL _CRPerformMenuKeyEquivalent(CRKey key, NSEventModifierFlags flags) {
    return _cr_perform_menu_key(key, key, 0, flags);
}

NSString *_CRMenuItemShortcutText(NSMenuItem *item) {
    CRKey key;
    NSEventModifierFlags flags;
    if (!_CRMenuItemKey(item, &key, &flags) || _cr_item_has_search_key(item)) return nil;
    NSString *name = nil;
    switch (key) {
        /* The names as they are printed on the keyboards of the language */
        case CRKeyReturn: case CRKeyKeypadEnter: name = _CRLocalizedContext("key", @"Enter"); break;
        case CRKeyEscape: name = _CRLocalizedContext("key", @"Esc"); break;
        case CRKeyTab: name = _CRLocalizedContext("key", @"Tab"); break;
        case CRKeyBackspace: name = _CRLocalizedContext("key", @"Backspace"); break;
        case CRKeyDelete: name = _CRLocalizedContext("key", @"Del"); break;
        case CRKeyInsert: name = @"Ins"; break;
        case CRKeyUp: name = _CRLocalizedContext("key", @"Up"); break;
        case CRKeyDown: name = _CRLocalizedContext("key", @"Down"); break;
        case CRKeyLeft: name = _CRLocalizedContext("key", @"Left"); break;
        case CRKeyRight: name = _CRLocalizedContext("key", @"Right"); break;
        case CRKeyHome: name = _CRLocalizedContext("key", @"Home"); break;
        case CRKeyEnd: name = _CRLocalizedContext("key", @"End"); break;
        case CRKeyPageUp: name = _CRLocalizedContext("key", @"PgUp"); break;
        case CRKeyPageDown: name = _CRLocalizedContext("key", @"PgDn"); break;
        case CRKeyMenu: name = @"Menu"; break;
        case ' ': name = _CRLocalizedContext("key", @"Space"); break;
        default:
            if (key >= CRKeyF1 && key <= CRKeyF35) {
                name = [NSString stringWithFormat:@"F%d", (int)(key - CRKeyF1) + 1];
            } else {
                name = item.keyEquivalent.uppercaseString;
            }
    }
#ifdef _WIN32
    NSString *command = _CRLocalizedContext("key", @"Win");
#else
    NSString *command = @"Super"; /* as the desktops of Linux call it, in every language */
#endif
    NSMutableString *out = [NSMutableString string];
    if (flags & NSEventModifierFlagCommand) [out appendFormat:@"%@+", command];
    if (flags & NSEventModifierFlagControl) [out appendFormat:@"%@+", _CRLocalizedContext("key", @"Ctrl")];
    if (flags & NSEventModifierFlagOption) [out appendFormat:@"%@+", _CRLocalizedContext("key", @"Alt")];
    if (flags & NSEventModifierFlagShift) [out appendFormat:@"%@+", _CRLocalizedContext("key", @"Shift")];
    [out appendString:name];
    return out;
}

/* --- Keys of a window --- */

NSButton *_CRFindKeyButton(NSView *root, NSString *key) {
    if ([root isKindOfClass:[NSButton class]] && [[(NSButton *)root keyEquivalent] isEqualToString:key]) {
        return (NSButton *)root;
    }
    for (NSView *sub in root.subviews) {
        NSButton *b = _CRFindKeyButton(sub, key);
        if (b) return b;
    }
    return nil;
}

@interface NSTextField (CREscape)
- (BOOL)_cancelUserEditing;
- (BOOL)_cancelSearchEditing;
- (BOOL)_delegateDoesCommand:(SEL)command;
- (NSTableView *)_cellTable;
@end

@interface NSTableView (CREscape)
- (BOOL)_cellBased;
- (NSInteger)_editableColumnOfSelectedRow;
- (BOOL)_cellField:(NSTextField *)field key:(NSInteger)kind;
@end

/* The field of a cell which a table without views made, as it is edited: AppKit's cell editor does not take an Escape
   the delegate leaves alone, the window's Cancel button gets it (measured on a Mac; a view based table consumes it) */
static BOOL _cr_is_cell_based_editor(NSView *view) {
    if (![view isKindOfClass:[NSTextField class]]) return NO;
    NSTableView *table = [(NSTextField *)view _cellTable];
    return table && [table _cellBased];
}

/* F2 is the table's which has the focus, if it can edit its selected row with it */
static BOOL _cr_table_edits_with_key(NSWindow *window, CRKey key) {
    if (key != CRKeyF1 + 1 || ![window.firstResponder isKindOfClass:[NSTableView class]]) return NO;
    return [(NSTableView *)window.firstResponder _editableColumnOfSelectedRow] >= 0;
}

/* The first object which answers the action: the responder chain from the first responder (the views, their
   controllers, the window), the window's delegate, its window controller, then the application and its delegate */
static id _cr_escape_target(NSWindow *window, NSResponder *start, SEL action) {
    NSResponder *r = start;
    for (int depth = 0; r && depth < 128; depth++, r = r.nextResponder) {
        /* (a table has cancelOperation: for the edit of a cell, and passes it on: the table is not the one to ask) */
        if ([r isKindOfClass:[NSTableView class]] && sel_isEqual(action, @selector(cancelOperation:))) continue;
        if ([r respondsToSelector:action]) return r;
    }
    if ([window respondsToSelector:action]) return window;
    id delegate = window.delegate;
    if (delegate && [delegate respondsToSelector:action]) return delegate;
    NSResponder *controller = window.windowController;
    if (controller && [controller respondsToSelector:action]) return controller;
    if ([NSApp respondsToSelector:action]) return NSApp;
    id appDelegate = NSApp.delegate;
    if (appDelegate && [appDelegate respondsToSelector:action]) return appDelegate;
    return nil;
}

static BOOL g_keyReachedView; /* see _CRWindowKeyReachedView */

BOOL _CRWindowKeyReachedView(void) {
    return g_keyReachedView;
}

BOOL _CRWindowTakeKeyReachedView(void) {
    BOOL reached = g_keyReachedView;
    g_keyReachedView = NO;
    return reached;
}

/* Escape without a button for it: AppKit sends cancelOperation:, and when nobody has that, cancel:, along the
   responder chain. A text field whose text the user changed only gives up its edit. A window with no such handler
   does nothing (it is not closed). */
static BOOL _cr_escape_cancel(NSWindow *window, CRViewPeer focus, unsigned keycode, NSEventModifierFlags flags) {
    NSResponder *start = window.firstResponder;
    if (start == window) {
        /* the first responder is not known: the nearest view around the widget with the focus */
        NSView *v = _crb_focus_view(focus);
        if (v) start = v;
    }
    if ([start isKindOfClass:[NSTextField class]] && [(NSTextField *)start _cancelUserEditing]) return YES;
    /* a focused view which handles keyDown: itself has the key first */
    if ([start isKindOfClass:[NSView class]]) {
        if (_CRViewKeyDown((NSView *)start, CRKeyEscape, keycode, flags)) return YES;
        g_keyReachedView = YES;
    }
    SEL actions[2] = { @selector(cancelOperation:), NSSelectorFromString(@"cancel:") };
    for (int i = 0; i < 2; i++) {
        id target = _cr_escape_target(window, start, actions[i]);
        if (target) {
            /* (an action returns nothing: -performSelector: would retain what it did not return) */
            IMP imp = class_getMethodImplementation(object_getClass(target), actions[i]);
            ((void (*)(id, SEL, id))(void *)imp)(target, actions[i], window);
            return YES;
        }
    }
    /* nobody has it: the cell editor of a table without views ends its edit (the table's cancelOperation:) */
    if (_cr_is_cell_based_editor((NSView *)start)) {
        NSTextField *field = (NSTextField *)start;
        if ([[field _cellTable] _cellField:field key:0]) return YES;
    }
    return NO;
}

/* Escape presses the button whose key equivalent is Escape (Cancel), Return the default button */
static BOOL _cr_window_key_pressed(NSWindow *window, NSEvent *event, CRViewPeer focus, CRKey key, unsigned keycode,
                                   NSEventModifierFlags flags) {
    /* local event monitors see the key first (a shortcut field that records the next key pressed) */
    BOOL modifierOnly = key >= CRKeyShift && key <= CRKeyShiftLock;
    if (!modifierOnly) _CRMenuBarForgetAlt();
    if (!modifierOnly && _CRRunLocalKeyMonitors(event)) {
        return YES;
    }
    /* F10, and Alt with the letter of a menu (after the key equivalents, which the menu bar asks for itself) */
    if (!modifierOnly && _CRMenuBarKeyEvent(window, event)) return YES;
    if (flags & (NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand)) {
        /* Key equivalents of the main menu (matched literally). The editing keys stay with a text field or
           text view that has the focus: they do their own cut, copy, paste, select all and undo. */
        BOOL editing = _crb_focus_is_editing_text(focus);
        /* (a layout of another script is looked at by the Latin letter of the place of the key) */
        CRKey typed = key;
        key = _crb_shortcut_key(key, keycode, flags);
        CRKey lower = _crb_key_to_lower(key);
        BOOL editingKey = (flags & NSEventModifierFlagControl) &&
                          !(flags & (NSEventModifierFlagOption | NSEventModifierFlagCommand)) &&
                          (lower == 'x' || lower == 'c' || lower == 'v' || lower == 'a' || lower == 'z' ||
                           lower == 'y');
        if (editing && editingKey && (lower == 'z' || lower == 'y')) {
            /* Undo (Control+Z) and Redo (Control+Shift+Z, Control+Y) of the text: as the Edit menu's undo: and redo:
               through the responder chain of the focused view, which for a field ends at its window's undo manager
               (the menu need not have the items) */
            BOOL redo = lower == 'y' || (flags & NSEventModifierFlagShift);
            SEL action = redo ? @selector(redo:) : @selector(undo:);
            NSView *view = _crb_focus_view(focus);
            id target = view ? _CRTargetForAction(action, view) : nil;
            if (!target) return NO;
            [NSApp sendAction:action to:target from:nil];
            return YES;
        }
        if (editing && editingKey) return NO;
        /* Control+Shift+/ is the search in the modern menus, also when an item has it. A window without the menu bar can't
           open it: the item is performed there. */
        if (_cr_key_opens_search(typed, key, keycode, flags) && _CRMenuBarOpenSearch(window)) return YES;
        return _cr_perform_menu_key(typed, key, keycode, flags);
    }
    /* A key with no Control, Alt or Super runs the main menu item whose key equivalent is that bare key (the program
       set the mask to 0), as in AppKit, before the view sees the key. Not while text is typed (a text field, a text
       view) or an open popup has the key, and not the keys which buttons and focus navigation use, nor those which
       change the control with the focus (a slider, a group of radio buttons). */
    if (!modifierOnly && key != CRKeyEscape && key != CRKeyReturn && key != CRKeyKeypadEnter &&
        key != CRKeyTab && key != CRKeyBackTab && key != ' ' &&
        !(flags == 0 && (_CRViewUsesArrowKey(_crb_focus_view(focus), key) || _cr_table_edits_with_key(window, key)))) {
        if (!_crb_focus_is_typing(focus) && _cr_perform_menu_key(key, key, keycode, flags)) return YES;
    }
    NSString *equivalent = nil;
    if (key == CRKeyEscape) equivalent = @"\033";
    else if (key == CRKeyReturn || key == CRKeyKeypadEnter) equivalent = @"\r";
    if (!equivalent) return NO;
    /* (the cell editor of a table without views does not keep Escape: the delegate, then the button, have it) */
    if (_crb_focus_keeps_key(focus, key == CRKeyEscape) &&
        !(key == CRKeyEscape && _cr_is_cell_based_editor(_crb_focus_view(focus)))) {
        return NO;
    }
    NSButton *button = _CRFindKeyButton(window.contentView, equivalent);
    /* A text field being edited has the command first: the delegate of the field editor (Escape is cancelOperation:
       also when no button has it; Return only goes here when a button takes it, else the field's own Return does) */
    NSView *focusView = (key == CRKeyEscape || (button && button.enabled)) ? _crb_focus_view(focus) : nil;
    if ([focusView isKindOfClass:[NSTextField class]] && [(NSTextField *)focusView isEditable] &&
        [(NSTextField *)focusView _delegateDoesCommand:key == CRKeyEscape ? @selector(cancelOperation:)
                                                                          : @selector(insertNewline:)]) {
        return YES;
    }
    /* a search field with a text clears it, before the Cancel button has the key (measured on macOS) */
    if (key == CRKeyEscape && [focusView isKindOfClass:[NSSearchField class]] &&
        [(NSTextField *)focusView _cancelSearchEditing]) {
        return YES;
    }
    if (button && button.enabled) {
        [button performClick:nil];
        return YES;
    }
    if (key == CRKeyEscape) return _cr_escape_cancel(window, focus, keycode, flags);
    return NO;
}

/* The key is the current event while the window handles it (monitors, key equivalents, the buttons it presses) */
BOOL _CRWindowKeyPressed(NSWindow *window, CRViewPeer focus, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    _CRExpansionToolTipDismiss();
    NSEvent *ev = _CRMakeKeyEvent(NSEventTypeKeyDown, key, keycode, flags);
    ev.window = window;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    g_keyReachedView = NO;
    BOOL used =_cr_window_key_pressed(window, ev, focus, key, keycode, flags);
    if (used) g_keyReachedView = NO; /* (nobody is to ask for it after a key which was used) */
    _CRSetCurrentEvent(prevEvent);
    return used;
}
