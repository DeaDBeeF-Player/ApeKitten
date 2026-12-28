/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRKey.h: toolkit-neutral key codes and pointer buttons, what a backend gives the shared event code.
 *
 * A CRKey says which key it is after the keyboard layout and Shift. It is not the hardware key code, which is passed
 * separately; NSEvent.keyCode (the macOS virtual key code) is made from both.
 *   - A key which types a character is that character's Unicode code point ('a', 'A', ' ', '+').
 *   - Another key which types the same character (the keypad) is CRKeyAlternate | code point: it has the character,
 *     but it is not the key a key equivalent names.
 *   - A key without a character of its own is one of the named values below.
 */
#ifndef APEKITTEN_CR_KEY_H
#define APEKITTEN_CR_KEY_H

#include <stdint.h>

typedef uint32_t CRKey;

enum {
    CRKeyNone = 0, /* a key with no character and no name here */
    CRKeyCharacterMask = 0x001fffff,
    CRKeyAlternate = 0x00200000,
    CRKeyNamed = 0x00400000,

    CRKeyReturn,
    CRKeyKeypadEnter,
    CRKeyEscape,
    CRKeyBackspace,
    CRKeyTab,
    CRKeyBackTab, /* Shift+Tab, where the keyboard layout makes it a key of its own */
    CRKeyDelete,  /* forward delete */
    CRKeyInsert,
    CRKeyHome,
    CRKeyEnd,
    CRKeyPageUp,
    CRKeyPageDown,
    CRKeyUp,
    CRKeyDown,
    CRKeyLeft,
    CRKeyRight,
    CRKeyMenu, /* the key for the context menu */

    /* the modifier keys, left and right alike: CRKeyShift to CRKeyShiftLock */
    CRKeyShift,
    CRKeyControl,
    CRKeyOption,  /* Alt, AltGr */
    CRKeyCommand, /* the Super or Windows key */
    CRKeyCapsLock,
    CRKeyShiftLock,

    CRKeyF1, /* F2 to F35 follow */
    CRKeyF12 = CRKeyF1 + 11,
    CRKeyF24 = CRKeyF1 + 23, /* the last one with a Windows key code */
    CRKeyF35 = CRKeyF1 + 34
};

/* The code point of the character the key types, 0 for a named key */
static inline uint32_t CRKeyUnicode(CRKey key) {
    return (key & CRKeyNamed) ? 0 : (key & CRKeyCharacterMask);
}

/* The pointer buttons, as X11 numbers them; 8 and up are the side buttons (4 to 7 are the wheel there) */
enum {
    CRButtonPrimary = 1,
    CRButtonMiddle = 2,
    CRButtonSecondary = 3
};

#endif /* APEKITTEN_CR_KEY_H */
