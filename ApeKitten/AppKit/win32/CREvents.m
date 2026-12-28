/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What the shared event code asks of the system (backend/_crb_events.h): keys, modifiers, the pointer and the focus */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "_cr_win32_drag.h"

/* --- Keys --- */

NSEventModifierFlags _cr_win32_modifiers(void) {
    NSEventModifierFlags flags = 0;
    if (GetKeyState(VK_SHIFT) < 0) flags |= NSEventModifierFlagShift;
    if (GetKeyState(VK_CONTROL) < 0) flags |= NSEventModifierFlagControl;
    if (GetKeyState(VK_MENU) < 0) flags |= NSEventModifierFlagOption;
    if (GetKeyState(VK_LWIN) < 0 || GetKeyState(VK_RWIN) < 0) flags |= NSEventModifierFlagCommand;
    if (GetKeyState(VK_CAPITAL) & 1) flags |= NSEventModifierFlagCapsLock;
    return flags;
}

CRKey _cr_win32_named_key(WPARAM virtualKey, LPARAM lparam) {
    BOOL extended = (HIWORD(lparam) & KF_EXTENDED) != 0;
    switch (virtualKey) {
        case VK_RETURN: return extended ? CRKeyKeypadEnter : CRKeyReturn;
        case VK_ESCAPE: return CRKeyEscape;
        case VK_BACK: return CRKeyBackspace;
        case VK_TAB: return GetKeyState(VK_SHIFT) < 0 ? CRKeyBackTab : CRKeyTab;
        case VK_DELETE: return CRKeyDelete;
        case VK_INSERT: return CRKeyInsert;
        case VK_HOME: return CRKeyHome;
        case VK_END: return CRKeyEnd;
        case VK_PRIOR: return CRKeyPageUp;
        case VK_NEXT: return CRKeyPageDown;
        case VK_UP: return CRKeyUp;
        case VK_DOWN: return CRKeyDown;
        case VK_LEFT: return CRKeyLeft;
        case VK_RIGHT: return CRKeyRight;
        case VK_APPS: return CRKeyMenu;
        case VK_SHIFT: return CRKeyShift;
        case VK_CONTROL: return CRKeyControl;
        case VK_MENU: return CRKeyOption;
        case VK_LWIN:
        case VK_RWIN: return CRKeyCommand;
        case VK_CAPITAL: return CRKeyCapsLock;
        case VK_MULTIPLY: return CRKeyAlternate | '*';
        case VK_ADD: return CRKeyAlternate | '+';
        case VK_SUBTRACT: return CRKeyAlternate | '-';
        case VK_DECIMAL: {
            /* a comma on the keyboards of many languages */
            uint32_t c = MapVirtualKeyW(VK_DECIMAL, MAPVK_VK_TO_CHAR) & 0xffff;
            return CRKeyAlternate | (c ? c : '.');
        }
        case VK_DIVIDE: return CRKeyAlternate | '/';
        default: break;
    }
    if (virtualKey >= VK_NUMPAD0 && virtualKey <= VK_NUMPAD9) {
        return CRKeyAlternate | (CRKey)('0' + (virtualKey - VK_NUMPAD0));
    }
    if (virtualKey >= VK_F1 && virtualKey <= VK_F24) return CRKeyF1 + (CRKey)(virtualKey - VK_F1);
    return CRKeyNone;
}

_CRWin32LayoutTranslate _cr_win32_layout_translate;

/* The keys whose characters the keyboard layout decides */
static BOOL _cr_layout_key(WPARAM virtualKey) {
    return (virtualKey >= 'A' && virtualKey <= 'Z') || (virtualKey >= '0' && virtualKey <= '9') ||
           virtualKey == VK_SPACE || (virtualKey >= VK_OEM_1 && virtualKey <= VK_OEM_3) ||
           (virtualKey >= VK_OEM_4 && virtualKey <= VK_OEM_8) || virtualKey == VK_OEM_102;
}

void _cr_win32_translate_message(const MSG *message) {
    BOOL down = message->message == WM_KEYDOWN || message->message == WM_SYSKEYDOWN;
    if (!_cr_win32_layout_translate || !down || !_cr_layout_key(message->wParam)) {
        TranslateMessage(message);
        return;
    }
    BYTE state[256];
    WCHAR text[4] = { 0 };
    if (!GetKeyboardState(state)) return;
    int n = _cr_win32_layout_translate((UINT)message->wParam, HIWORD(message->lParam) & 0xff, state, text, 4);
    for (int i = 0; i < n; i++) {
        PostMessageW(message->hwnd, message->message == WM_SYSKEYDOWN ? WM_SYSCHAR : WM_CHAR, text[i],
                     message->lParam);
    }
}

uint32_t _cr_win32_key_char(WPARAM virtualKey, LPARAM lparam) {
    BYTE state[256];
    if (!GetKeyboardState(state)) return 0;
    state[VK_CONTROL] = state[VK_LCONTROL] = state[VK_RCONTROL] = 0;
    state[VK_MENU] = state[VK_LMENU] = state[VK_RMENU] = 0;
    state[VK_LWIN] = state[VK_RWIN] = 0;
    WCHAR text[4] = { 0 };
    UINT scan = HIWORD(lparam) & 0xff;
    int n;
    if (_cr_win32_layout_translate && _cr_layout_key(virtualKey)) {
        n = _cr_win32_layout_translate((UINT)virtualKey, scan, state, text, 4);
    } else {
        /* 4: the state of the keyboard (a dead key) is left as it is */
        n = ToUnicodeEx((UINT)virtualKey, scan, state, text, 4, 4, GetKeyboardLayout(0));
    }
    if (!n || text[0] < 0x20 || (text[0] >= 0xd800 && text[0] < 0xe000)) return 0;
    return text[0];
}

/* As on macOS, a shortcut is found by a Latin character also when the layout types another script (Cyrillic, Greek,
   Hebrew, ...): that of the virtual key, which such layouts keep where the US keyboard has it */
CRKey _cr_win32_shortcut_key(CRKey key, WPARAM virtualKey, NSEventModifierFlags flags) {
    if (!(flags & (NSEventModifierFlagControl | NSEventModifierFlagCommand))) return key;
    /* (Latin letters with their accents end here) */
    if (key && (key <= 0x24f || CRKeyUnicode(key) == 0 || (key & CRKeyAlternate))) return key;
    BOOL shift = (flags & NSEventModifierFlagShift) != 0;
    if (virtualKey >= 'A' && virtualKey <= 'Z') return (CRKey)(shift ? virtualKey : virtualKey - 'A' + 'a');
    if (virtualKey >= '0' && virtualKey <= '9') return (CRKey)virtualKey;
    static const struct { WPARAM virtualKey; char plain; } punctuation[] = {
        { VK_OEM_1, ';' }, { VK_OEM_PLUS, '=' }, { VK_OEM_COMMA, ',' }, { VK_OEM_MINUS, '-' },
        { VK_OEM_PERIOD, '.' }, { VK_OEM_2, '/' }, { VK_OEM_3, '`' }, { VK_OEM_4, '[' }, { VK_OEM_5, '\\' },
        { VK_OEM_6, ']' }, { VK_OEM_7, '\'' },
    };
    for (size_t i = 0; i < sizeof(punctuation) / sizeof(punctuation[0]); i++) {
        if (punctuation[i].virtualKey == virtualKey) return (CRKey)punctuation[i].plain;
    }
    return key;
}

CRKey _crb_shortcut_key(CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    if (!(flags & (NSEventModifierFlagControl | NSEventModifierFlagCommand))) return key;
    /* the virtual key of the place of the key (Cyrillic, Greek, ... layouts keep the Latin one) */
    UINT virtualKey = MapVirtualKeyW(keycode & 0xff, MAPVK_VSC_TO_VK);
    return virtualKey ? _cr_win32_shortcut_key(key, virtualKey, flags) : key;
}

CRKey _crb_key_without_shift(CRKey key, unsigned keycode) {
    UINT virtualKey = MapVirtualKeyW(keycode & 0xff, MAPVK_VSC_TO_VK);
    if (!virtualKey || !_cr_layout_key(virtualKey)) return key;
    BYTE state[256] = { 0 };
    WCHAR text[4] = { 0 };
    int n = _cr_win32_layout_translate
        ? _cr_win32_layout_translate(virtualKey, keycode & 0xff, state, text, 4)
        : ToUnicodeEx(virtualKey, keycode & 0xff, state, text, 4, 4, GetKeyboardLayout(0));
    return n == 1 && text[0] > ' ' ? text[0] : key; /* (not a dead key) */
}

NSUInteger _crb_letters_in_layouts(unsigned keycode, uint32_t *letters, NSUInteger max) {
    if (keycode & 0x100) return 0; /* (an extended key types no letter) */
    HKL layouts[16];
    int count = GetKeyboardLayoutList(16, layouts);
    NSUInteger found = 0;
    for (int i = 0; i < count && found < max; i++) {
        UINT virtualKey = MapVirtualKeyExW(keycode, MAPVK_VSC_TO_VK, layouts[i]);
        if (!virtualKey || !_cr_layout_key(virtualKey)) continue;
        BYTE state[256] = { 0 };
        WCHAR text[4] = { 0 };
        if (ToUnicodeEx(virtualKey, keycode, state, text, 4, 4, layouts[i]) == 1 && text[0] > 0x24f) {
            letters[found++] = text[0];
        }
    }
    return found;
}

BOOL _crb_layout_has_other_script(CRKey key, unsigned keycode) {
    (void)key; (void)keycode; /* (the thread has one active layout) */
    const UINT keyOfA = 0x1e;
    UINT virtualKey = MapVirtualKeyW(keyOfA, MAPVK_VSC_TO_VK);
    if (!virtualKey) return NO;
    BYTE state[256] = { 0 };
    WCHAR text[4] = { 0 };
    int n = _cr_win32_layout_translate
        ? _cr_win32_layout_translate(virtualKey, keyOfA, state, text, 4)
        : ToUnicodeEx(virtualKey, keyOfA, state, text, 4, 4, GetKeyboardLayout(0));
    return n == 1 && text[0] > 0x24f;
}

/* The hardware key code here is the scan code with the extended bit already (CRInput.m) */
unsigned _crb_scan_code(unsigned keycode) {
    return keycode;
}

CRKey _crb_key_to_lower(CRKey key) {
    uint32_t c = CRKeyUnicode(key);
    if (!c) return key;
    return (key & CRKeyAlternate) | _crb_char_to_lower(c);
}

BOOL _crb_char_is_upper(uint32_t c) {
    return c <= 0xffff && IsCharUpperW((WCHAR)c);
}

uint32_t _crb_char_to_lower(uint32_t c) {
    if (c > 0xffff) return c;
    return (uint32_t)(uintptr_t)CharLowerW((LPWSTR)(uintptr_t)c) & 0xffff;
}

/* --- The input devices --- */

BOOL _crb_pointer_on_screen(NSPoint *point) {
    POINT p, origin = { 0, 0 };
    MONITORINFO info = { .cbSize = sizeof(info) };
    if (!GetCursorPos(&p) || !GetMonitorInfoW(MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY), &info)) return NO;
    double scale = GetDpiForSystem() / 96.0;
    *point = NSMakePoint(p.x / scale, (info.rcMonitor.bottom - p.y) / scale);
    return YES;
}

NSUInteger _crb_pressed_mouse_buttons(void) {
    BOOL swapped = GetSystemMetrics(SM_SWAPBUTTON) != 0;
    NSUInteger buttons = 0;
    if (GetAsyncKeyState(swapped ? VK_RBUTTON : VK_LBUTTON) < 0) buttons |= 1 << 0;
    if (GetAsyncKeyState(swapped ? VK_LBUTTON : VK_RBUTTON) < 0) buttons |= 1 << 1;
    if (GetAsyncKeyState(VK_MBUTTON) < 0) buttons |= 1 << 2;
    return buttons;
}

NSEventModifierFlags _crb_modifier_flags(void) {
    NSUInteger dragged;
    if (_cr_win32_drag_modifiers(&dragged)) return (NSEventModifierFlags)dragged;
    return _cr_win32_modifiers();
}

/* --- The peer with the keyboard focus --- */

NSView *_crb_focus_view(CRViewPeer focus) {
    return _cr_win32_view_nsview(_cr_win32_view(focus));
}

BOOL _crb_focus_is_editing_text(CRViewPeer focus) {
    for (_CRWin32View *v = _cr_win32_view(focus); v; v = v->parent) {
        if (v->editsText) return YES;
    }
    return NO;
}

/* An open popup list of the system has a message loop of its own, so only text is typed */
BOOL _crb_focus_is_typing(CRViewPeer focus) {
    return _crb_focus_is_editing_text(focus);
}

BOOL _crb_focus_keeps_key(CRViewPeer focus, BOOL escape) {
    for (_CRWin32View *v = _cr_win32_view(focus); v; v = v->parent) {
        if ([v keepsKeyEscape:escape]) return YES;
    }
    return NO;
}

#endif /* _WIN32 */
