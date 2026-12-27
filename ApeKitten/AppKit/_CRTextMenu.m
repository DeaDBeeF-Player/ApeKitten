/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The menu of a text field and of a text view as a modern menu: the commands which the menu of the toolkit has, performed by
 * the view itself (-cut: and so on), which is also asked whether they are possible (-validateMenuItem:). A view with a menu
 * of its own (-menu, -menuForEvent:) shows that one instead: it never comes here. No toolkit header or type.
 */
#import "_CRControls.h"
#import <objc/runtime.h>
#import "../Foundation/_CRLocalization.h"
#import "_CRMenus.h"
#import "_CRModernMenu.h"
#import "_CRModernMenuController.h"

/* Without the "&" before the access key: a modern menu chooses the keys itself. Some languages have the key in
   parentheses after the title: "复制(&C)". */
static NSString *_cr_tm_plain(NSString *title) {
    NSRange mark = [title rangeOfString:@"&"];
    if (mark.location == NSNotFound) return title;
    NSUInteger at = mark.location;
    if (at > 0 && at + 2 < title.length && [title characterAtIndex:at - 1] == '(' && [title characterAtIndex:at + 2] == ')') {
        mark = NSMakeRange(at - 1, 4);
    }
    return [[title substringToIndex:mark.location] stringByAppendingString:[title substringFromIndex:NSMaxRange(mark)]];
}

static NSMenu *_cr_tm_menu(NSView *view) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    BOOL secure = [view isKindOfClass:[NSSecureTextField class]];
    void (^add)(SEL, NSString *) = ^(SEL action, NSString *fallback) {
        NSString *title = _crb_edit_title(action) ?: fallback;
        if (!title) return;
        NSMenuItem *item = [menu addItemWithTitle:_cr_tm_plain(title) action:action keyEquivalent:@""];
        item.target = view;
        if (secure && (sel_isEqual(action, @selector(cut:)) || sel_isEqual(action, @selector(copy:)))) {
            item.action = NULL; /* a password doesn't leave its field */
            item.enabled = NO;
        }
    };
    add(@selector(undo:), nil);
    if (menu.numberOfItems > 0) {
        [menu itemAtIndex:0].target = nil; /* the changes of a field are undone by its window */
        [menu addItem:[NSMenuItem separatorItem]];
    }
    add(@selector(cut:), _CRLocalized(@"Cu&t"));
    add(@selector(copy:), _CRLocalized(@"&Copy"));
    add(@selector(paste:), _CRLocalized(@"&Paste"));
    add(@selector(delete:), nil);
    [menu addItem:[NSMenuItem separatorItem]];
    add(@selector(selectAll:), _CRLocalized(@"Select &All"));
    if (_crb_edit_validate([view _peer], @selector(_insertEmoji:))) add(@selector(_insertEmoji:), nil);
    return menu;
}

@implementation NSView (CRTextMenu)
- (void)_insertEmoji:(id)sender {
    (void)sender;
    _crb_edit_perform([self _peer], @selector(_insertEmoji:));
}
@end

BOOL _CRTextMenuShow(NSView *view, NSRect rect, CRPopupSide side, unsigned button) {
    if (!view || !_CRModernMenusInUse()) return NO;
    /* The text field in a menu has none: there is one menu at a time, and that of the toolkit would get no input */
    if ([view.window isKindOfClass:[_CRPopupWindow class]]) return YES;
    NSMenu *menu = _cr_tm_menu(view);
    /* (by the mouse it opens where that is, on some systems only when the button is up again) */
    _CRModernMenuOpening opening = { side, button, side != CRPopupSideAtPoint, 0.0, 0 };
    __block BOOL shown = NO;
    _CRContextMenuRun(menu, ^{ shown = _CRModernMenuRun(menu, view, rect, opening); });
    return shown;
}
