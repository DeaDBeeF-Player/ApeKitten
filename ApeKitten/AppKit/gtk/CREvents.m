/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What the shared event code asks of GTK (backend/_crb_events.h), the same for both GTK versions */

#import "_cr_internal_gtk.h"

/* --- Key values and modifier states --- */

static const struct {
    guint keyval;
    CRKey key;
} g_namedKeys[] = {
    /* the first entry of a key is the one _CRGdkKeyvalFromKey gives */
    { GDK_KEY_Return, CRKeyReturn },
    { GDK_KEY_KP_Enter, CRKeyKeypadEnter },
    { GDK_KEY_Escape, CRKeyEscape },
    { GDK_KEY_BackSpace, CRKeyBackspace },
    { GDK_KEY_Tab, CRKeyTab },
    { GDK_KEY_ISO_Left_Tab, CRKeyBackTab },
    { GDK_KEY_Delete, CRKeyDelete },
    { GDK_KEY_Insert, CRKeyInsert },
    { GDK_KEY_Home, CRKeyHome },
    { GDK_KEY_End, CRKeyEnd },
    { GDK_KEY_Page_Up, CRKeyPageUp },
    { GDK_KEY_Page_Down, CRKeyPageDown },
    { GDK_KEY_Up, CRKeyUp },
    { GDK_KEY_Down, CRKeyDown },
    { GDK_KEY_Left, CRKeyLeft },
    { GDK_KEY_Right, CRKeyRight },
    { GDK_KEY_Menu, CRKeyMenu },
    { GDK_KEY_Shift_L, CRKeyShift }, { GDK_KEY_Shift_R, CRKeyShift },
    { GDK_KEY_Control_L, CRKeyControl }, { GDK_KEY_Control_R, CRKeyControl },
    { GDK_KEY_Alt_L, CRKeyOption }, { GDK_KEY_Alt_R, CRKeyOption },
    { GDK_KEY_Meta_L, CRKeyOption }, { GDK_KEY_Meta_R, CRKeyOption },
    { GDK_KEY_ISO_Level3_Shift, CRKeyOption },
    { GDK_KEY_Super_L, CRKeyCommand }, { GDK_KEY_Super_R, CRKeyCommand },
    { GDK_KEY_Hyper_L, CRKeyCommand }, { GDK_KEY_Hyper_R, CRKeyCommand },
    { GDK_KEY_Caps_Lock, CRKeyCapsLock },
    { GDK_KEY_Shift_Lock, CRKeyShiftLock },
    /* the keypad with Num Lock off */
    { GDK_KEY_KP_Tab, CRKeyTab },
    { GDK_KEY_KP_Delete, CRKeyDelete },
    { GDK_KEY_KP_Insert, CRKeyInsert },
    { GDK_KEY_KP_Home, CRKeyHome },
    { GDK_KEY_KP_End, CRKeyEnd },
    { GDK_KEY_KP_Page_Up, CRKeyPageUp },
    { GDK_KEY_KP_Page_Down, CRKeyPageDown },
    { GDK_KEY_KP_Up, CRKeyUp },
    { GDK_KEY_KP_Down, CRKeyDown },
    { GDK_KEY_KP_Left, CRKeyLeft },
    { GDK_KEY_KP_Right, CRKeyRight },
};

/* The hardware key code of X11 and Wayland is the Linux (evdev) code plus 8. Its main block is the scan code; of the
   extended keys only the modifiers are told apart here, the others are known by their key value. */
unsigned _crb_scan_code(unsigned keycode) {
    unsigned code = keycode >= 8 ? keycode - 8 : 0;
    switch (code) {
        case 97: return 0x11D;  /* right Control */
        case 100: return 0x138; /* right Alt */
        case 125: return 0x15B; /* left Super */
        case 126: return 0x15C; /* right Super */
        default: return code <= 0x58 ? code : 0;
    }
}

/* As on macOS, a shortcut is found by a Latin character also when the layout types another script: the one of the
   place of the key on a US keyboard (the Linux key code is the index) */
CRKey _crb_shortcut_key(CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    if (!(flags & (NSEventModifierFlagControl | NSEventModifierFlagCommand))) return key;
    /* (Latin letters with their accents end here) */
    if (key && (key <= 0x24f || CRKeyUnicode(key) == 0 || (key & CRKeyAlternate))) return key;
    static const char usKeys[] = "\0\0" "1234567890" "-=" "\0\0" "qwertyuiop" "[]" "\0\0" "asdfghjkl" ";'`" "\0"
                                 "\\" "zxcvbnm" ",./";
    unsigned code = keycode >= 8 ? keycode - 8 : 0;
    if (code >= sizeof(usKeys) - 1 || !usKeys[code]) return key;
    char c = usKeys[code];
    if ((flags & NSEventModifierFlagShift) && c >= 'a' && c <= 'z') c = (char)(c - 'a' + 'A');
    return (CRKey)c;
}

#if CR_GTK == 3
gboolean (*_cr_gtk_keymap_entries)(GdkKeymap *keymap, guint keycode, GdkKeymapKey **keys, guint **keyvals, gint *count) =
    gdk_keymap_get_entries_for_keycode;
#endif

/* What a hardware key types in each layout (group) with each level. NO: nothing is given back. */
static BOOL _cr_keymap_of_keycode(unsigned keycode, GdkKeymapKey **keys, guint **keyvals, gint *count) {
    GdkDisplay *display = gdk_display_get_default();
#if CR_GTK == 3
    GdkKeymap *keymap = gdk_keymap_get_for_display(display);
    if (!_cr_gtk_keymap_entries(keymap, keycode, keys, keyvals, count)) return NO;
    /* On Wayland GDK 3 gives for each level the key value of the first one ("/" for Shift and "/" too). Asked for a single
       level it gives the right one. */
    for (gint i = 0; i < *count; i++) (*keyvals)[i] = gdk_keymap_lookup_key(keymap, &(*keys)[i]);
    return YES;
#else
    return gdk_display_map_keycode(display, keycode, keys, keyvals, count);
#endif
}

CRKey _crb_key_without_shift(CRKey key, unsigned keycode) {
    guint keyval = _CRGdkKeyvalFromKey(key), *keyvals = NULL;
    GdkKeymapKey *keys = NULL;
    gint count = 0;
    if (!_cr_keymap_of_keycode(keycode, &keys, &keyvals, &count)) return key;
    /* level 0 is the key alone, 1 with Shift; the group (the layout) is the one which has the character */
    CRKey plain = key;
    for (gint i = 0; i < count && plain == key; i++) {
        if (keys[i].level != 1 || keyvals[i] != keyval) continue;
        for (gint j = 0; j < count; j++) {
            if (keys[j].group == keys[i].group && keys[j].level == 0) plain = _CRKeyFromGdk(keyvals[j]) ?: key;
        }
    }
    g_free(keys);
    g_free(keyvals);
    return plain;
}

NSUInteger _crb_letters_in_layouts(unsigned keycode, uint32_t *letters, NSUInteger max) {
    guint *keyvals = NULL;
    GdkKeymapKey *keys = NULL;
    gint count = 0;
    if (!_cr_keymap_of_keycode(keycode, &keys, &keyvals, &count)) return 0;
    /* the groups are the layouts, level 0 is the key alone */
    NSUInteger found = 0;
    for (gint i = 0; i < count && found < max; i++) {
        guint32 c = keys[i].level == 0 ? gdk_keyval_to_unicode(keyvals[i]) : 0;
        if (c > 0x24f) letters[found++] = c;
    }
    g_free(keys);
    g_free(keyvals);
    return found;
}

BOOL _crb_layout_has_other_script(CRKey key, unsigned keycode) {
    /* The layouts are the groups. Which one is active is not asked: it is the one in which this key types that character.
       When a Latin one does so too, it is that. */
    const unsigned keyOfA = 38;
    guint keyval = _CRGdkKeyvalFromKey(key), *keyvals = NULL, *letters = NULL;
    GdkKeymapKey *keys = NULL, *letterKeys = NULL;
    gint count = 0, letterCount = 0;
    BOOL other = NO, latin = NO;
    if (_cr_keymap_of_keycode(keycode, &keys, &keyvals, &count) &&
        _cr_keymap_of_keycode(keyOfA, &letterKeys, &letters, &letterCount)) {
        for (gint i = 0; i < count; i++) {
            if (keyvals[i] != keyval) continue;
            for (gint j = 0; j < letterCount; j++) {
                if (letterKeys[j].group != keys[i].group || letterKeys[j].level != 0) continue;
                if (gdk_keyval_to_unicode(letters[j]) > 0x24f) other = YES;
                else latin = YES;
            }
        }
    }
    g_free(keys);
    g_free(keyvals);
    g_free(letterKeys);
    g_free(letters);
    return other && !latin;
}

CRKey _CRKeyFromGdk(guint keyval) {
    for (size_t i = 0; i < G_N_ELEMENTS(g_namedKeys); i++) {
        if (g_namedKeys[i].keyval == keyval) return g_namedKeys[i].key;
    }
    if (keyval >= GDK_KEY_F1 && keyval <= GDK_KEY_F35) return CRKeyF1 + (keyval - GDK_KEY_F1);
    guint32 c = gdk_keyval_to_unicode(keyval);
    if (!c) return CRKeyNone;
    /* a key value which is not the one of its character (the keypad) stays apart */
    return gdk_unicode_to_keyval(c) == keyval ? c : (CRKeyAlternate | c);
}

guint _CRGdkKeyvalFromKey(CRKey key) {
    for (size_t i = 0; i < G_N_ELEMENTS(g_namedKeys); i++) {
        if (g_namedKeys[i].key == key) return g_namedKeys[i].keyval;
    }
    if (key >= CRKeyF1 && key <= CRKeyF35) return GDK_KEY_F1 + (key - CRKeyF1);
    return CRKeyUnicode(key) ? gdk_unicode_to_keyval(CRKeyUnicode(key)) : GDK_KEY_VoidSymbol;
}

NSEventModifierFlags _CRModifierFlagsFromGdk(GdkModifierType state) {
    NSEventModifierFlags flags = 0;
    if (state & GDK_SHIFT_MASK) flags |= NSEventModifierFlagShift;
    if (state & GDK_CONTROL_MASK) flags |= NSEventModifierFlagControl;
    if (state & GDK_ALT_MASK) flags |= NSEventModifierFlagOption;
    if (state & GDK_SUPER_MASK) flags |= NSEventModifierFlagCommand;
    if (state & GDK_LOCK_MASK) flags |= NSEventModifierFlagCapsLock;
    return flags;
}

GdkModifierType _CRGdkStateFromModifierFlags(NSEventModifierFlags flags) {
    GdkModifierType state = 0;
    if (flags & NSEventModifierFlagShift) state |= GDK_SHIFT_MASK;
    if (flags & NSEventModifierFlagControl) state |= GDK_CONTROL_MASK;
    if (flags & NSEventModifierFlagOption) state |= GDK_ALT_MASK;
    if (flags & NSEventModifierFlagCommand) state |= GDK_SUPER_MASK;
    return state;
}

CRKey _crb_key_to_lower(CRKey key) {
    guint32 c = CRKeyUnicode(key);
    if (!c) return key;
    guint32 lower = gdk_keyval_to_unicode(gdk_keyval_to_lower(gdk_unicode_to_keyval(c)));
    return lower ? (key & CRKeyAlternate) | lower : key;
}

BOOL _crb_char_is_upper(uint32_t c) {
    return g_unichar_isupper(c) ? YES : NO;
}

uint32_t _crb_char_to_lower(uint32_t c) {
    return g_unichar_tolower(c);
}

/* --- The input devices --- */

/* Current input device state, as reported by the default seat. */
static GdkModifierType _cr_device_modifier_state(BOOL pointer) {
    GdkDisplay *display = gdk_display_get_default();
    GdkSeat *seat = display ? gdk_display_get_default_seat(display) : NULL;
    if (!seat) {
        return (GdkModifierType)0;
    }
    GdkDevice *device = pointer ? gdk_seat_get_pointer(seat) : gdk_seat_get_keyboard(seat);
    return device ? _cr_gtk_device_modifier_state(device) : (GdkModifierType)0;
}

/* GTK 4 cannot tell where the pointer is outside of its windows */
BOOL _crb_pointer_on_screen(NSPoint *point) {
    double x, y;
    GdkRectangle primary;
    if (!_cr_gtk_pointer_on_screen(&x, &y) || !_cr_gtk_monitor_geometry(0, &primary, NULL)) return NO;
    *point = NSMakePoint(x, (CGFloat)(primary.y + primary.height) - y);
    return YES;
}

NSUInteger _crb_pressed_mouse_buttons(void) {
    GdkModifierType state = _cr_device_modifier_state(YES);
    NSUInteger buttons = 0;
    if (state & GDK_BUTTON1_MASK) buttons |= (1 << 0);
    if (state & GDK_BUTTON3_MASK) buttons |= (1 << 1); /* right */
    if (state & GDK_BUTTON2_MASK) buttons |= (1 << 2); /* middle */
    return buttons;
}

NSEventModifierFlags _crb_modifier_flags(void) {
    return _CRModifierFlagsFromGdk(_cr_device_modifier_state(NO));
}

void _crb_wait_for_event(void) {
    g_main_context_iteration(g_main_context_default(), TRUE);
}

/* --- Keys which are held --- */

static guint g_heldKeycode; /* of the last key which went down, 0 when it is up */

void _CRGtkKeyWentDown(guint keycode) {
    _CRKeyRepeats = keycode != 0 && keycode == g_heldKeycode;
    g_heldKeycode = keycode;
}

void _CRGtkKeyWentUp(guint keycode) {
    if (keycode == g_heldKeycode) g_heldKeycode = 0;
}

void _CRGtkForgetHeldKey(void) {
    g_heldKeycode = 0;
}

/* --- The widget with the keyboard focus --- */

NSView *_crb_focus_view(CRViewPeer focus) {
    for (GtkWidget *p = focus; p; p = gtk_widget_get_parent(p)) {
        NSView *v = (__bridge NSView *)g_object_get_data(G_OBJECT(p), "cr-nsview");
        if (v) return v;
    }
    return nil;
}

BOOL _crb_focus_is_editing_text(CRViewPeer focus) {
    for (GtkWidget *p = focus; p; p = gtk_widget_get_parent(p)) {
        if (GTK_IS_EDITABLE(p) || GTK_IS_TEXT_VIEW(p)) return YES;
    }
    return NO;
}

BOOL _crb_focus_is_typing(CRViewPeer focus) {
    for (GtkWidget *p = focus; p; p = gtk_widget_get_parent(p)) {
        if (GTK_IS_EDITABLE(p) || GTK_IS_TEXT_VIEW(p) || GTK_IS_POPOVER(p)) return YES;
    }
    return NO;
}

BOOL _crb_focus_keeps_key(CRViewPeer focus, BOOL escape) {
    for (GtkWidget *p = focus; p; p = gtk_widget_get_parent(p)) {
        /* A popover which is open (a drop down list) closes itself on these keys, not the window under it */
        if (GTK_IS_POPOVER(p)) return YES;
        /* Return in a text view is a new line, on a focused button it is that button's own press. On a check box or a
           radio button it is not (in GTK's own windows neither): the default button has it. */
        if (!escape && (GTK_IS_TEXT_VIEW(p) || (GTK_IS_BUTTON(p) && !GTK_IS_CHECK_BUTTON(p)))) return YES;
        /* Return on a table with editable cells edits the cell of the selected row: the table has the key before the
           default button (the table's keyDown: in AppKit). Escape or Return while a cell is being edited ends the edit,
           handled by the cell. */
        if (_crb_view_keeps_return(p) && (!escape || GTK_IS_ENTRY(p))) return YES;
    }
    return NO;
}
