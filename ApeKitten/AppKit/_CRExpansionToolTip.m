/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* When an expansion tool tip opens and closes (_CRExpansionToolTip.h) */

#import "_CRExpansionToolTip.h"
#import "_CREvents.h"
#import "backend/_crb_view.h"

NSTimeInterval _CRExpansionToolTipDelay = 0.5;

/* While one shows: how often it is looked at whether its label is still there as it was (it may be moved, hidden, given
   another text or closed with its window without a motion of the pointer) */
#define CR_CHECK_INTERVAL 0.2

static NSHashTable<NSTextField *> *g_fields;

/* The label under the pointer whose text is cut off, and how it was when the pointer came. A program may use one label for
   several places. */
static __weak NSTextField *g_field;
static NSRect g_frame; /* in the window */
static NSString *g_text;
static BOOL g_active; /* the program was the active one: it goes when the user turns to another program */
static BOOL g_shown;
static NSTimer *g_timer;

void _CRExpansionToolTipAddField(NSTextField *field) {
    if (!g_fields) g_fields = [NSHashTable weakObjectsHashTable];
    [g_fields addObject:field];
}

NSTextField *_CRExpansionToolTipField(void) {
    return g_shown ? g_field : nil;
}

static void _cr_close(void) {
    [g_timer invalidate];
    g_timer = nil;
    if (g_shown) _crb_expansion_tip_hide();
    g_shown = NO;
}

static void _cr_forget(void) {
    _cr_close();
    g_field = nil;
    g_text = nil;
}

static BOOL _cr_can_expand(NSTextField *field) {
    return field.allowsExpansionToolTips && field.window.isVisible && !field.isHiddenOrHasHiddenAncestor &&
           field.toolTip.length == 0 && [field _textIsCutOff];
}

static NSRect _cr_frame_in_window(NSTextField *field) {
    return [field convertRect:field.bounds toView:nil];
}

static BOOL _cr_is_unchanged(NSTextField *field) {
    return field && _cr_can_expand(field) && NSEqualRects(_cr_frame_in_window(field), g_frame) &&
           [field.stringValue isEqualToString:g_text] && NSApp.isActive == g_active;
}

static void _cr_check(void) {
    if (!_cr_is_unchanged(g_field)) _cr_forget();
}

static void _cr_open(void) {
    g_timer = nil;
    NSTextField *field = g_field;
    if (!_cr_is_unchanged(field) || ![field _showExpansionToolTip]) {
        _cr_forget();
        return;
    }
    g_shown = YES;
    g_timer = [NSTimer scheduledTimerWithTimeInterval:CR_CHECK_INTERVAL repeats:YES block:^(NSTimer *timer) {
        (void)timer;
        _cr_check();
    }];
}

void _CRExpansionToolTipPointerAt(NSView *root, NSPoint point) {
    if (!g_fields) return;
    NSWindow *window = root.window;
    NSTextField *found = nil;
    for (NSTextField *field in g_fields.allObjects) {
        if (!window || field.window != window || _CRTrackingRoot(field) != _CRTrackingRoot(root)) continue;
        /* (the visible rect of a view which does not clip is not limited to its bounds) */
        NSPoint inField = [field convertPoint:point fromView:nil];
        if (!NSPointInRect(inField, field.bounds) || !NSPointInRect(inField, field.visibleRect)) continue;
        if (_cr_can_expand(field)) {
            found = field;
            break;
        }
    }
    if (!found) {
        _cr_forget();
        return;
    }
    if (found == g_field && _cr_is_unchanged(found)) return; /* (also when it was dismissed) */
    _cr_forget();
    g_field = found;
    g_frame = _cr_frame_in_window(found);
    g_text = [found.stringValue copy];
    g_active = NSApp.isActive;
    g_timer = [NSTimer scheduledTimerWithTimeInterval:_CRExpansionToolTipDelay repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        _cr_open();
    }];
}

void _CRExpansionToolTipPointerLeft(void) {
    _cr_forget();
}

void _CRExpansionToolTipDismiss(void) {
    _cr_close();
}
