/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSCursor: the cursors, by their CSS names, and which one the pointer shows. No toolkit header or type. */

#import "_CRWindow.h"
#import <pthread.h>

/* The cursor state. -set is the one way a program says what the pointer looks like: the cursor and a serial which the
   input code of the backend compares around a motion event (a view which set a cursor in mouseMoved: wins over the
   cursor rects). The backend puts the name on the window or widget under the pointer (_crb_cursor_apply). */
NSUInteger _CRCursorSetSerial;
static NSCursor *g_currentCursor;
static NSMutableArray<NSCursor *> *g_cursorStack;
static NSInteger g_cursorHideCount;
static BOOL g_cursorHiddenUntilMove;

@implementation NSCursor {
    NSString *_name;
}

/* The cursors by their CSS name: one object each, whatever thread asks first. (The cursor state above is the main
   thread's: it goes to a window at once.) */
+ (instancetype)_cursorWithName:(NSString *)name {
    static NSMutableDictionary<NSString *, NSCursor *> *cursors;
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&lock);
    if (!cursors) cursors = [NSMutableDictionary dictionary];
    NSCursor *c = cursors[name];
    if (!c) {
        c = [[NSCursor alloc] init];
        c->_name = name;
        cursors[name] = c;
    }
    pthread_mutex_unlock(&lock);
    return c;
}

+ (NSCursor *)arrowCursor { return [self _cursorWithName:@"default"]; }
+ (NSCursor *)IBeamCursor { return [self _cursorWithName:@"text"]; }
+ (NSCursor *)IBeamCursorForVerticalLayout { return [self _cursorWithName:@"vertical-text"]; }
+ (NSCursor *)crosshairCursor { return [self _cursorWithName:@"crosshair"]; }
+ (NSCursor *)closedHandCursor { return [self _cursorWithName:@"grabbing"]; }
+ (NSCursor *)openHandCursor { return [self _cursorWithName:@"grab"]; }
+ (NSCursor *)pointingHandCursor { return [self _cursorWithName:@"pointer"]; }
+ (NSCursor *)resizeLeftCursor { return [self _cursorWithName:@"w-resize"]; }
+ (NSCursor *)resizeRightCursor { return [self _cursorWithName:@"e-resize"]; }
+ (NSCursor *)resizeLeftRightCursor { return [self _cursorWithName:@"ew-resize"]; }
+ (NSCursor *)resizeUpCursor { return [self _cursorWithName:@"n-resize"]; }
+ (NSCursor *)resizeDownCursor { return [self _cursorWithName:@"s-resize"]; }
+ (NSCursor *)resizeUpDownCursor { return [self _cursorWithName:@"ns-resize"]; }
+ (NSCursor *)disappearingItemCursor { return [self _cursorWithName:@"no-drop"]; }
+ (NSCursor *)operationNotAllowedCursor { return [self _cursorWithName:@"not-allowed"]; }
+ (NSCursor *)dragLinkCursor { return [self _cursorWithName:@"alias"]; }
+ (NSCursor *)dragCopyCursor { return [self _cursorWithName:@"copy"]; }
+ (NSCursor *)contextualMenuCursor { return [self _cursorWithName:@"context-menu"]; }

+ (NSCursor *)currentCursor { return g_currentCursor ? g_currentCursor : [self arrowCursor]; }

- (const char *)_cursorName { return _name.UTF8String; }

/* What the pointer shows for the cursor with this name (NULL: the default one): nothing while it is hidden */
const char *_CRCursorVisibleName(const char *name) {
    return (g_cursorHideCount > 0 || g_cursorHiddenUntilMove) ? "none" : name;
}

const char *_CRCursorSetName(void) {
    return g_currentCursor ? [g_currentCursor _cursorName] : NULL;
}

void _CRCursorMouseMoved(void) {
    g_cursorHiddenUntilMove = NO;
}

/* Shows the current cursor on the window under the pointer */
static void _cr_cursor_show(void) {
    _crb_cursor_apply(_CRCursorVisibleName(_CRCursorSetName()));
}

- (void)set {
    g_currentCursor = self;
    _CRCursorSetSerial++;
    _cr_cursor_show();
}

- (void)push {
    if (!g_cursorStack) g_cursorStack = [NSMutableArray array];
    [g_cursorStack addObject:[NSCursor currentCursor]];
    [self set];
}

+ (void)pop {
    NSCursor *previous = g_cursorStack.lastObject;
    if (!previous) return;
    [g_cursorStack removeLastObject];
    [previous set];
}

- (void)pop { [NSCursor pop]; }

+ (void)hide {
    g_cursorHideCount++;
    _cr_cursor_show();
}

+ (void)unhide {
    if (g_cursorHideCount > 0) g_cursorHideCount--;
    _cr_cursor_show();
}

+ (void)setHiddenUntilMouseMoves:(BOOL)flag {
    g_cursorHiddenUntilMove = flag;
    _cr_cursor_show();
}

@end
