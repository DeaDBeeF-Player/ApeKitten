/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CREvents.h"

/* Set when a key press reached the end of the responder chain in NSResponder's keyDown: (see _CRViewKeyDown) */
BOOL g_cr_key_down_unhandled = NO;
/* The same for mouseDown:, rightMouseDown: and scrollWheel: (GTK 3 lets the native widgets have what nobody took) */
BOOL g_cr_mouse_unhandled = NO;
/* The same for contextMenuKeyDown: and showContextMenuForSelection: */
BOOL g_cr_menu_key_unhandled = NO;

@implementation NSResponder

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { return YES; }
- (BOOL)resignFirstResponder { return YES; }

- (NSUndoManager *)undoManager {
    return self.nextResponder.undoManager;
}

- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    return next ? [next validateProposedFirstResponder:responder forEvent:event] : YES;
}

- (void)mouseDown:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseDown:event];
    else g_cr_mouse_unhandled = YES;
}
- (void)mouseUp:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseUp:event];
}
- (void)mouseDragged:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseDragged:event];
}
- (void)mouseMoved:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseMoved:event];
}
- (void)mouseEntered:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseEntered:event];
}
- (void)mouseExited:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseExited:event];
}
- (void)cursorUpdate:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next cursorUpdate:event];
}
- (void)rightMouseDown:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next rightMouseDown:event];
    else g_cr_mouse_unhandled = YES;
}
- (void)rightMouseUp:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next rightMouseUp:event];
}
- (void)rightMouseDragged:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next rightMouseDragged:event];
}
- (void)otherMouseDown:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next otherMouseDown:event];
    else g_cr_mouse_unhandled = YES;
}
- (void)otherMouseUp:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next otherMouseUp:event];
}
- (void)otherMouseDragged:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next otherMouseDragged:event];
}
- (void)flagsChanged:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next flagsChanged:event];
}
- (void)scrollWheel:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next scrollWheel:event];
    else g_cr_mouse_unhandled = YES;
}
- (void)keyDown:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) {
        [next keyDown:event];
    }
    else {
        /* Nobody in the chain took the key: the toolkit widget that delivered it should run its default handling (focus
           navigation, activation) as AppKit would hand the key on to the system. A keyDown: that does not call
           super, or whose chain ends in a responder that does something with the key, consumes it. */
        g_cr_key_down_unhandled = YES;
    }
}
- (void)keyUp:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next keyUp:event];
}
- (void)contextMenuKeyDown:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next contextMenuKeyDown:event];
    else g_cr_menu_key_unhandled = YES;
}
- (void)showContextMenuForSelection:(id)sender {
    NSResponder *next = self.nextResponder;
    if (next) [next showContextMenuForSelection:sender];
    else g_cr_menu_key_unhandled = YES;
}

@end
