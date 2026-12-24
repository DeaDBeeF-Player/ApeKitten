/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Windows, views, layout, input, the event loop and alerts of the Win32 backend. Most windows are never shown: what a
 * view draws is read from the window's back buffer, and input is posted to its HWND as the system would.
 *
 * CR_TEST_SHOTS (a folder): window.png, a picture of a window of custom views, is written there.
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#import "../ApeKitten/AppKit/backend/_crb_alert.h"
#import "../ApeKitten/AppKit/backend/_crb_theme.h"
#import "win32/test_png.h"
#import "test_harness.h"
#include <commctrl.h>
#include <stdlib.h>

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

static void pump(void) {
    _CRPlatformPumpMainLoop(30);
}

/* --- A view which records what it is told --- */

@interface CRTestView : NSView {
@public
    NSColor *fill;
    BOOL flipped, accepts, tracks, handsKeysOn;
    NSMutableArray<NSString *> *log;
    NSPoint lastPoint;
    NSInteger lastClickCount;
    NSEventModifierFlags lastFlags;
    double scrollX, scrollY;
    NSString *lastCharacters;
    int draws;
}
@end

@implementation CRTestView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        log = [NSMutableArray array];
        [self addTrackingArea:[[NSTrackingArea alloc]
            initWithRect:NSZeroRect
                 options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways |
                         NSTrackingInVisibleRect
                   owner:self
                userInfo:nil]];
    }
    return self;
}

- (BOOL)isFlipped { return flipped; }
- (BOOL)acceptsFirstResponder { return accepts; }

- (void)drawRect:(NSRect)dirtyRect {
    draws++;
    [fill setFill];
    [NSBezierPath fillRect:self.bounds];
    /* a mark at the view's origin, to see which way y points */
    [[NSColor blackColor] setFill];
    [NSBezierPath fillRect:NSMakeRect(0, 0, 6, 6)];
}

- (void)record:(NSString *)what event:(NSEvent *)event {
    [log addObject:what];
    lastPoint = [self convertPoint:event.locationInWindow fromView:nil];
    lastClickCount = event.clickCount;
    lastFlags = event.modifierFlags;
}

- (void)mouseDown:(NSEvent *)event {
    [self record:@"down" event:event];
    if (tracks) {
        for (;;) {
            NSEvent *next =
                [self.window nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp];
            [self record:next.type == NSEventTypeLeftMouseUp ? @"tracked-up" : @"tracked-drag" event:next];
            if (next.type == NSEventTypeLeftMouseUp) break;
        }
    }
}
- (void)mouseUp:(NSEvent *)event { [self record:@"up" event:event]; }
- (void)mouseDragged:(NSEvent *)event { [self record:@"drag" event:event]; }
- (void)rightMouseDown:(NSEvent *)event { [self record:@"right-down" event:event]; }
- (void)rightMouseUp:(NSEvent *)event { [self record:@"right-up" event:event]; }
- (void)otherMouseDown:(NSEvent *)event { [self record:@"other-down" event:event]; }
- (void)mouseMoved:(NSEvent *)event { [self record:@"moved" event:event]; }
- (void)mouseEntered:(NSEvent *)event { [log addObject:@"entered"]; }
- (void)mouseExited:(NSEvent *)event { [log addObject:@"exited"]; }
- (void)scrollWheel:(NSEvent *)event {
    scrollX += event.scrollingDeltaX;
    scrollY += event.scrollingDeltaY;
}
- (void)keyDown:(NSEvent *)event {
    if (handsKeysOn) {
        [super keyDown:event];
        return;
    }
    [log addObject:@"key-down"];
    lastCharacters = event.characters;
    lastFlags = event.modifierFlags;
}
- (void)keyUp:(NSEvent *)event { [log addObject:@"key-up"]; }
- (void)flagsChanged:(NSEvent *)event {
    [log addObject:@"flags"];
    lastFlags = event.modifierFlags;
}
- (void)resetCursorRects {
    if (accepts) [self addCursorRect:self.bounds cursor:[NSCursor IBeamCursor]];
}

@end

static NSWindow *new_window(int width, int height) {
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, width, height)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    return window;
}

static CRTestView *new_view(NSRect frame, NSColor *colour) {
    CRTestView *view = [[CRTestView alloc] initWithFrame:frame];
    view->fill = colour;
    return view;
}

/* A window of 200x100 whose content view draws white, with a red view at (20, 10, 60x30) from its bottom left */
static NSWindow *window_with_child(CRTestView **content, CRTestView **child) {
    NSWindow *window = new_window(200, 100);
    *content = new_view(NSMakeRect(0, 0, 200, 100), [NSColor whiteColor]);
    *child = new_view(NSMakeRect(20, 10, 60, 30), [NSColor redColor]);
    (*child)->accepts = YES;
    window.contentView = *content;
    [*content addSubview:*child];
    pump();
    return window;
}

/* --- Messages, in pixels of the client area; the windows of these tests are 100 points high --- */

/* The client area point of a point of the window (y up) */
static LPARAM at(NSWindow *window, double x, double y) {
    double scale = window.backingScaleFactor;
    int height = (int)window.contentView.frame.size.height;
    return MAKELPARAM((int)(x * scale), (int)((height - y) * scale));
}

static void post(NSWindow *window, UINT message, WPARAM wparam, LPARAM lparam) {
    PostMessageW(_cr_win32_window_hwnd(window), message, wparam, lparam);
}

/* The keys held, as GetKeyState sees them; 0: none */
static void hold(int virtualKey) {
    BYTE state[256] = { 0 };
    if (virtualKey) state[virtualKey] = 0x80;
    SetKeyboardState(state);
}

static void post_key(NSWindow *window, int virtualKey) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW((UINT)virtualKey, MAPVK_VK_TO_VSC) << 16);
    post(window, WM_KEYDOWN, (WPARAM)virtualKey, lparam);
    post(window, WM_KEYUP, (WPARAM)virtualKey, lparam | (LPARAM)0xC0000000);
    pump();
}

static NSUInteger count_of(CRTestView *view, NSString *what) {
    NSUInteger n = 0;
    for (NSString *entry in view->log) {
        if ([entry isEqualToString:what]) n++;
    }
    return n;
}

/* The back buffer's pixel at a point of the window (y up) */
static uint32_t window_px(CGImageRef image, NSWindow *window, double x, double y) {
    double scale = window.backingScaleFactor;
    int height = (int)window.contentView.frame.size.height;
    return image_px(image, (int)(x * scale), (int)((height - y) * scale));
}

/* --- Creation --- */

static void test_window_creation(void) {
    NSWindow *window = new_window(320, 240);
    ASSERT_TRUE([window _windowPeer] != NULL);
    HWND hwnd = _cr_win32_window_hwnd(window);
    ASSERT_TRUE(hwnd != NULL && !IsWindowVisible(hwnd));
    ASSERT_TRUE(!window.isVisible);
    ASSERT_TRUE(window.contentView != nil);
    ASSERT_TRUE(window.contentView.window == window);
    ASSERT_TRUE(window.contentView.superview != nil);

    RECT client;
    GetClientRect(hwnd, &client);
    double scale = window.backingScaleFactor;
    ASSERT_DOUBLE_EQ(client.right, 320 * scale, 1);
    ASSERT_DOUBLE_EQ(client.bottom, 240 * scale, 1);

    window.title = @"A title \u2013 with UTF-8";
    WCHAR title[64];
    GetWindowTextW(hwnd, title, 64);
    ASSERT_TRUE(wcscmp(title, L"A title \x2013 with UTF-8") == 0);

    [window setContentSize:NSMakeSize(400, 300)];
    pump();
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.width, 400, 1);
    ASSERT_DOUBLE_EQ(window.contentView.bounds.size.height, 300, 1);
    ASSERT_DOUBLE_EQ(window.frame.size.width, 400, 1);
}

/* A window which has grown is painted after its layout: until then it shows its background, not the black which the
   system has there; so does a control which asks for what is behind it */
static void test_grown_window_shows_its_background(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    ASSERT_TRUE(_cr_win32_window_render(window) != NULL);
    RECT before, outer;
    GetClientRect(hwnd, &before);
    GetWindowRect(hwnd, &outer);
    SetWindowPos(hwnd, NULL, 0, 0, outer.right - outer.left + 100, outer.bottom - outer.top + 60,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    CRThemeRGB c = _crb_theme()->windowBackground;
    COLORREF wanted = RGB((int)(c.r * 255 + 0.5), (int)(c.g * 255 + 0.5), (int)(c.b * 255 + 0.5));
    int x = before.right + 50, y = before.bottom + 30;

    HDC dc = GetDC(hwnd);
    PatBlt(dc, 0, 0, before.right + 100, before.bottom + 60, BLACKNESS);
    SendMessageW(hwnd, WM_ERASEBKGND, (WPARAM)dc, 0);
    COLORREF right = GetPixel(dc, x, 10), below = GetPixel(dc, 10, y);
    COLORREF painted = GetPixel(dc, 10, 10); /* (where a control went away: the last picture) */

    HDC memory = CreateCompatibleDC(dc);
    HBITMAP bitmap = CreateCompatibleBitmap(dc, before.right + 100, before.bottom + 60);
    HGDIOBJ old = SelectObject(memory, bitmap);
    PatBlt(memory, 0, 0, before.right + 100, before.bottom + 60, BLACKNESS);
    SendMessageW(hwnd, WM_ERASEBKGND, (WPARAM)memory, 0);
    COLORREF behindRight = GetPixel(memory, x, 10), behindBelow = GetPixel(memory, 10, y);
    COLORREF behindPainted = GetPixel(memory, 10, 10);
    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
    ReleaseDC(hwnd, dc);
    [window close];

    ASSERT_EQ(right, wanted);
    ASSERT_EQ(below, wanted);
    ASSERT_EQ(painted, RGB(255, 255, 255));
    ASSERT_EQ(behindRight, wanted);
    ASSERT_EQ(behindBelow, wanted);
    ASSERT_EQ(behindPainted, RGB(255, 255, 255));
}

static void test_window_destroyed_with_its_owner(void) {
    NSScreen *screen = [NSScreen mainScreen];
    ASSERT_TRUE(screen.frame.size.width > 0 && screen.backingScaleFactor >= 1);
    HWND hwnd = NULL;
    @autoreleasepool {
        NSWindow *window = new_window(100, 100);
        hwnd = _cr_win32_window_hwnd(window);
        ASSERT_TRUE(IsWindow(hwnd));
    }
    ASSERT_TRUE(!IsWindow(hwnd));
    NSWindow *window = new_window(100, 100);
    DestroyWindow(_cr_win32_window_hwnd(window));
    ASSERT_TRUE([window _windowPeer] == NULL);
}

/* --- Layout --- */

static void test_layout_frames_and_autoresizing(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    ASSERT_DOUBLE_EQ(content.bounds.size.width, 200, 0.5);
    ASSERT_DOUBLE_EQ(child.bounds.size.width, 60, 0.5);
    NSPoint origin = [child convertPoint:NSZeroPoint toView:nil];
    ASSERT_DOUBLE_EQ(origin.x, 20, 0.5);
    ASSERT_DOUBLE_EQ(origin.y, 10, 0.5);

    child.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [window setContentSize:NSMakeSize(260, 140)];
    pump();
    ASSERT_DOUBLE_EQ(child.bounds.size.width, 120, 0.5);
    origin = [child convertPoint:NSZeroPoint toView:nil];
    ASSERT_DOUBLE_EQ(origin.y, 50, 0.5);
}

/* A view which counts how often layout asks for its size */
@interface CRCountedView : NSView {
@public
    int asked;
    CGFloat wide;
}
@end

@implementation CRCountedView
- (NSSize)intrinsicContentSize {
    asked++;
    return NSMakeSize(wide, 20);
}
@end

static void pin(NSView *view, NSView *into, CGFloat margin) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [into addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:into.leadingAnchor constant:margin],
        [view.trailingAnchor constraintEqualToAnchor:into.trailingAnchor constant:-margin],
        [view.topAnchor constraintEqualToAnchor:into.topAnchor constant:margin],
        [view.bottomAnchor constraintEqualToAnchor:into.bottomAnchor constant:-margin],
    ]];
}

/* Two contents of a window take turns, as the panes of a preferences window do. The one with tab views in each other is
   not measured over and over for one of these turns, and no more often for a later one. */
static void test_layout_measures_a_nested_view_a_few_times(void) {
    NSWindow *window = new_window(200, 100);
    NSView *plain = new_view(NSMakeRect(0, 0, 200, 100), [NSColor whiteColor]);
    NSView *nested = new_view(NSMakeRect(0, 0, 400, 300), [NSColor whiteColor]);
    CRCountedView *counted = [[CRCountedView alloc] initWithFrame:NSZeroRect];
    counted->wide = 60;
    NSView *into = nested;
    for (int i = 0; i < 3; i++) {
        NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 200, 150)];
        NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:@"page"];
        NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 180, 120)];
        item.label = @"Page";
        item.view = page;
        [tabs addTabViewItem:item];
        pin(tabs, into, 4);
        into = page;
    }
    pin(counted, into, 4);

    int turns[4];
    for (int i = 0; i < 4; i++) {
        window.contentView = plain;
        [window setContentSize:NSMakeSize(200, 100)];
        pump();
        counted->asked = 0;
        window.contentView = nested;
        [window setContentSize:NSMakeSize(400, 300)];
        pump();
        turns[i] = counted->asked;
    }
    printf("(asked %d, %d, %d, %d times) ", turns[0], turns[1], turns[2], turns[3]);
    ASSERT_TRUE(turns[1] > 0);
    ASSERT_EQ(turns[2], turns[1]);
    ASSERT_EQ(turns[3], turns[1]);
    ASSERT_TRUE(turns[1] <= 60);

    /* a size which changes counts at once */
    counted->wide = 500;
    [counted invalidateIntrinsicContentSize];
    pump();
    ASSERT_TRUE(counted.frame.size.width >= 500);
    ASSERT_TRUE(window.contentView.frame.size.width > 500);
}

static void test_layout_constraints(void) {
    NSWindow *window = new_window(200, 100);
    CRTestView *content = new_view(NSMakeRect(0, 0, 200, 100), [NSColor whiteColor]);
    CRTestView *child = new_view(NSZeroRect, [NSColor redColor]);
    window.contentView = content;
    child.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [child.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:8],
        [child.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-8],
        [child.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [child.heightAnchor constraintEqualToConstant:20],
    ]];
    pump();
    ASSERT_DOUBLE_EQ(child.bounds.size.width, 184, 0.5);
    ASSERT_DOUBLE_EQ(child.bounds.size.height, 20, 0.5);
    NSPoint origin = [child convertPoint:NSZeroPoint toView:nil];
    ASSERT_DOUBLE_EQ(origin.x, 8, 0.5);
    ASSERT_DOUBLE_EQ(origin.y, 100 - 12 - 20, 0.5);

    /* the window is no smaller than its content's constraints */
    [child.widthAnchor constraintGreaterThanOrEqualToConstant:300].active = YES;
    pump();
    ASSERT_TRUE(window.frame.size.width >= 316);
}

/* The smallest size the user can give the window, in pixels with its borders */
static POINT smallest_size(NSWindow *window) {
    MINMAXINFO info;
    memset(&info, 0, sizeof(info));
    SendMessageW(_cr_win32_window_hwnd(window), WM_GETMINMAXINFO, 0, (LPARAM)&info);
    return info.ptMinTrackSize;
}

/* A line of text across the window (a status bar) holds the window at its width, also when it would end with an ellipsis
   (macOS 27: a window of 300 gets 530 wide for such a text of 514); one which resists less than
   NSLayoutPriorityWindowSizeStayPut lets the window become small */
static void test_smallest_size_with_a_line_of_text(void) {
    NSWindow *window = new_window(600, 100);
    NSTextField *label = [NSTextField labelWithString:@"A long line of text which says what the program is doing now"];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *content = window.contentView;
    [content addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:8],
        [label.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-8],
        [label.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-2],
    ]];
    pump();
    double scale = window.backingScaleFactor;
    ASSERT_TRUE(smallest_size(window).x > 200 * scale);
    NSLineBreakMode modes[] = { NSLineBreakByTruncatingTail, NSLineBreakByTruncatingHead, NSLineBreakByTruncatingMiddle };
    for (int i = 0; i < 3; i++) {
        label.lineBreakMode = modes[i];
        [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
        pump();
        ASSERT_TRUE(smallest_size(window).x > 200 * scale);
        [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
        pump();
        ASSERT_TRUE(smallest_size(window).x < 100 * scale);
    }
    [window setContentSize:NSMakeSize(250, 100)];
    pump();
    ASSERT_DOUBLE_EQ(window.frame.size.width, 250, 1);
    ASSERT_DOUBLE_EQ([label alignmentRectForFrame:label.frame].size.width, 234, 1);
}

/* The window does not become so narrow that its menu bar needs a second line */
static void test_smallest_size_with_a_menu_bar(void) {
    NSWindow *window = new_window(600, 100);
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"main"];
    for (NSString *title in @[ @"File", @"Edit", @"View", @"Playback", @"Window", @"Help" ]) {
        NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""];
        top.submenu = [[NSMenu alloc] initWithTitle:title];
        [top.submenu addItem:[[NSMenuItem alloc] initWithTitle:@"Do" action:NULL keyEquivalent:@""]];
        [main addItem:top];
    }
    NSApp.mainMenu = main;
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    HMENU bar = GetMenu(hwnd);
    int items = bar ? GetMenuItemCount(bar) : 0;
    POINT smallest = smallest_size(window);
    [window setContentSize:NSMakeSize(60, 100)];
    pump();
    RECT outer, first = { 0, 0, 0, 0 }, last = { 0, 0, 0, 0 };
    GetWindowRect(hwnd, &outer);
    if (items) {
        GetMenuItemRect(hwnd, bar, 0, &first);
        GetMenuItemRect(hwnd, bar, (UINT)items - 1, &last);
    }
    NSApp.mainMenu = nil;
    [window close];
    ASSERT_EQ(items, 6);
    ASSERT_EQ(outer.right - outer.left, smallest.x);
    ASSERT_EQ(first.top, last.top);
    ASSERT_TRUE(last.right <= outer.right);
}

/* NSApp.appearance repaints what a program draws itself too, in both directions */
static void test_appearance_repaints_the_windows(void) {
    NSWindow *window = new_window(200, 100);
    CRTestView *content = new_view(NSMakeRect(0, 0, 200, 100), [NSColor windowBackgroundColor]);
    window.contentView = content;
    [window makeKeyAndOrderFront:nil];
    pump();
    int draws[4];
    CGFloat brightness[3];
    draws[0] = content->draws;
    NSString *names[] = { NSAppearanceNameDarkAqua, NSAppearanceNameAqua, nil };
    for (int i = 0; i < 3; i++) {
        NSApp.appearance = names[i] ? [NSAppearance appearanceNamed:names[i]] : nil;
        pump();
        draws[i + 1] = content->draws;
        CGFloat green, blue, alpha;
        [[NSColor windowBackgroundColor] getRed:&brightness[i] green:&green blue:&blue alpha:&alpha];
    }
    [window close];
    ASSERT_TRUE(draws[1] > draws[0]);
    ASSERT_TRUE(draws[2] > draws[1]);
    ASSERT_TRUE(draws[3] > draws[2]);
    ASSERT_TRUE(brightness[0] < 0.5 && brightness[1] > 0.5);
}

/* --- Hit testing --- */

static void test_hit_testing(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    ASSERT_TRUE(child.window == window);
    ASSERT_TRUE([content hitTest:NSMakePoint(30, 20)] == child);
    ASSERT_TRUE([content hitTest:NSMakePoint(100, 20)] == content);
    ASSERT_TRUE([content hitTest:NSMakePoint(30, 80)] == content);
    ASSERT_TRUE([content hitTest:NSMakePoint(300, 20)] == nil);
    child.hidden = YES;
    pump();
    ASSERT_TRUE([content hitTest:NSMakePoint(30, 20)] == content);
    child.hidden = NO;
    [child removeFromSuperview];
    ASSERT_TRUE([content hitTest:NSMakePoint(30, 20)] == content);
    ASSERT_TRUE(child.window == nil);
}

/* --- Drawing --- */

static void test_draw_rect_into_the_back_buffer(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    CGImageRef image = _cr_win32_window_render(window);
    ASSERT_TRUE(image != NULL);
    ASSERT_DOUBLE_EQ(CGImageGetWidth(image), 200 * window.backingScaleFactor, 1);
    ASSERT_TRUE(content->draws > 0 && child->draws > 0);
    ASSERT_EQ(window_px(image, window, 150, 80), 0xFFFFFFFF);
    ASSERT_EQ(window_px(image, window, 50, 25), 0xFFFF0000);
    /* not flipped: the mark is at the bottom left of the view */
    ASSERT_EQ(window_px(image, window, 22, 12), 0xFF000000);
    ASSERT_EQ(window_px(image, window, 22, 38), 0xFFFF0000);
    ASSERT_EQ(window_px(image, window, 2, 2), 0xFF000000);

    child->flipped = YES;
    child->fill = [NSColor blueColor];
    [child setNeedsDisplay:YES];
    image = _cr_win32_window_render(window);
    ASSERT_EQ(window_px(image, window, 50, 25), 0xFF0000FF);
    ASSERT_EQ(window_px(image, window, 22, 38), 0xFF000000);
    ASSERT_EQ(window_px(image, window, 22, 12), 0xFF0000FF);

    /* a subview shows outside of its parent, unless that clips */
    CRTestView *inner = new_view(NSMakeRect(40, 0, 100, 10), [NSColor greenColor]);
    [child addSubview:inner];
    image = _cr_win32_window_render(window);
    ASSERT_EQ(window_px(image, window, 70, 32), 0xFF00FF00);
    ASSERT_EQ(window_px(image, window, 90, 32), 0xFF00FF00);
    child.clipsToBounds = YES;
    image = _cr_win32_window_render(window);
    ASSERT_EQ(window_px(image, window, 70, 32), 0xFF00FF00);
    ASSERT_EQ(window_px(image, window, 90, 32), 0xFFFFFFFF);

    child.hidden = YES;
    image = _cr_win32_window_render(window);
    ASSERT_EQ(window_px(image, window, 50, 25), 0xFFFFFFFF);
}

/* A view which shows a pixel buffer of its own, as a program which draws in software does: a bitmap context over the
   buffer, an image of it, scaled into the bounds without interpolation */
@interface CRBufferView : NSView {
@public
    BOOL flipped;
}
@end

@implementation CRBufferView

- (BOOL)isFlipped { return flipped; }

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    /* the top row is red and green, the bottom row blue and black */
    uint32_t pixels[4] = { 0x00FF0000u, 0x0000FF00u, 0x000000FFu, 0 };
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bitmap = CGBitmapContextCreate(pixels, 2, 2, 8, 8, space,
        (uint32_t)kCGImageAlphaNoneSkipFirst | (uint32_t)kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGImageRef image = CGBitmapContextCreateImage(bitmap);
    CGContextRelease(bitmap);

    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(context);
    CGContextSetInterpolationQuality(context, kCGInterpolationNone);
    CGContextDrawImage(context, NSRectToCGRect(self.bounds), image);
    CGContextRestoreGState(context);
    CGImageRelease(image);
}

@end

static void test_draw_rect_shows_a_pixel_buffer(void) {
    NSWindow *window = new_window(200, 100);
    CRTestView *content = new_view(NSMakeRect(0, 0, 200, 100), [NSColor whiteColor]);
    window.contentView = content;
    CRBufferView *view = [[CRBufferView alloc] initWithFrame:NSMakeRect(20, 10, 80, 40)];
    [content addSubview:view];
    pump();
    for (int flipped = 0; flipped < 2; flipped++) {
        view->flipped = flipped;
        [view setNeedsDisplay:YES];
        CGImageRef image = _cr_win32_window_render(window);
        ASSERT_TRUE(image != NULL);
        /* upside down in a flipped view, with sharp edges between the quadrants */
        ASSERT_EQ(window_px(image, window, 21, flipped ? 11 : 49), 0xFFFF0000);
        ASSERT_EQ(window_px(image, window, 59, flipped ? 29 : 31), 0xFFFF0000);
        ASSERT_EQ(window_px(image, window, 61, flipped ? 11 : 49), 0xFF00FF00);
        ASSERT_EQ(window_px(image, window, 59, flipped ? 31 : 29), 0xFF0000FF);
        ASSERT_EQ(window_px(image, window, 61, flipped ? 31 : 29), 0xFF000000);
        ASSERT_EQ(window_px(image, window, 101, 29), 0xFFFFFFFF);
    }
}

/* --- Mouse --- */

static void test_mouse_clicks_and_drags(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    hold(0);
    post(window, WM_LBUTTONDOWN, MK_LBUTTON, at(window, 30, 20));
    post(window, WM_MOUSEMOVE, MK_LBUTTON, at(window, 150, 60));
    post(window, WM_LBUTTONUP, 0, at(window, 150, 60));
    pump();
    ASSERT_EQ(count_of(child, @"down"), 1);
    ASSERT_EQ(count_of(child, @"drag"), 1);
    ASSERT_EQ(count_of(child, @"up"), 1);
    ASSERT_EQ(count_of(content, @"down") + count_of(content, @"up"), 0);
    ASSERT_DOUBLE_EQ(child->lastPoint.x, 130, 1);
    ASSERT_DOUBLE_EQ(child->lastPoint.y, 50, 1);
    /* the click gave the view which accepts it the focus */
    ASSERT_TRUE(window.firstResponder == child);

    [child->log removeAllObjects];
    post(window, WM_LBUTTONDOWN, MK_LBUTTON, at(window, 30, 20));
    post(window, WM_LBUTTONUP, 0, at(window, 30, 20));
    post(window, WM_LBUTTONDOWN, MK_LBUTTON, at(window, 30, 20));
    post(window, WM_LBUTTONUP, 0, at(window, 30, 20));
    pump();
    ASSERT_EQ(child->lastClickCount, 2);
    ASSERT_DOUBLE_EQ(child->lastPoint.x, 10, 1);
    ASSERT_DOUBLE_EQ(child->lastPoint.y, 10, 1);

    hold(VK_SHIFT);
    post(window, WM_RBUTTONDOWN, MK_RBUTTON, at(window, 100, 50));
    post(window, WM_RBUTTONUP, 0, at(window, 100, 50));
    post(window, WM_MBUTTONDOWN, MK_MBUTTON, at(window, 100, 50));
    post(window, WM_MBUTTONUP, 0, at(window, 100, 50));
    pump();
    hold(0);
    ASSERT_EQ(count_of(content, @"right-down"), 1);
    ASSERT_EQ(count_of(content, @"right-up"), 1);
    ASSERT_EQ(count_of(content, @"other-down"), 1);
    ASSERT_TRUE(content->lastFlags & NSEventModifierFlagShift);
}

static void test_mouse_tracking_loop(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    child->tracks = YES;
    post(window, WM_LBUTTONDOWN, MK_LBUTTON, at(window, 30, 20));
    post(window, WM_MOUSEMOVE, MK_LBUTTON, at(window, 40, 20));
    post(window, WM_MOUSEMOVE, MK_LBUTTON, at(window, 50, 20));
    post(window, WM_LBUTTONUP, 0, at(window, 50, 20));
    pump();
    ASSERT_EQ(count_of(child, @"tracked-drag"), 2);
    ASSERT_EQ(count_of(child, @"tracked-up"), 1);
    ASSERT_EQ(count_of(child, @"up"), 0);
    ASSERT_DOUBLE_EQ(child->lastPoint.x, 30, 1);
}

static void test_mouse_motion_wheel_and_cursor(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    _CRWin32Window *peer = _cr_win32_window_peer(window);
    /* sent, and checked before the loop runs: the real pointer is not over this window, so WM_MOUSELEAVE follows */
    SendMessageW(peer->hwnd, WM_MOUSEMOVE, 0, at(window, 30, 20));
    ASSERT_EQ(count_of(child, @"entered"), 1);
    ASSERT_EQ(count_of(child, @"moved"), 1);
    ASSERT_TRUE(peer->cursor == LoadCursorW(NULL, MAKEINTRESOURCEW(32513))); /* the I beam of its cursor rect */
    SendMessageW(peer->hwnd, WM_MOUSEMOVE, 0, at(window, 150, 60));
    ASSERT_TRUE(peer->cursor == LoadCursorW(NULL, MAKEINTRESOURCEW(32512)));
    pump();
    ASSERT_EQ(count_of(child, @"exited"), 1);

    /* the wheel's position is that of the screen */
    POINT p = { (int)(30 * window.backingScaleFactor), (int)(80 * window.backingScaleFactor) };
    ClientToScreen(peer->hwnd, &p);
    post(window, WM_MOUSEWHEEL, MAKEWPARAM(0, WHEEL_DELTA), MAKELPARAM(p.x, p.y));
    post(window, WM_MOUSEHWHEEL, MAKEWPARAM(0, WHEEL_DELTA), MAKELPARAM(p.x, p.y));
    pump();
    ASSERT_DOUBLE_EQ(child->scrollY, 1, 0.01);  /* away from the user: positive */
    ASSERT_DOUBLE_EQ(child->scrollX, -1, 0.01); /* to the right: negative */
}

static HWND g_under;
static HWND window_under_pointer(void) { return g_under; }

/* A native control is a window of its own, which gets the motion over it: the pointer is still in the areas around it */
static void test_mouse_tracking_goes_on_over_a_native_control(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(100, 10, 80, 24)];
    [content addSubview:field];
    [window orderFront:nil];
    pump();
    HWND top = _cr_win32_window_hwnd(window);
    HWND native = _cr_win32_view([field _peer])->hwnd;
    ASSERT_TRUE(native != NULL && IsChild(top, native));
    _cr_win32_window_under_pointer = window_under_pointer;
    [content->log removeAllObjects];
    [child->log removeAllObjects];

    /* onto the control: the window hears that the pointer left it */
    g_under = top;
    SendMessageW(top, WM_MOUSEMOVE, 0, at(window, 30, 20));
    ASSERT_EQ(count_of(content, @"entered"), 1);
    ASSERT_EQ(count_of(child, @"entered"), 1);
    g_under = native;
    SendMessageW(top, WM_MOUSELEAVE, 0, 0);
    ASSERT_EQ(count_of(content, @"exited"), 0);
    int moved = count_of(content, @"moved");
    SendMessageW(native, WM_MOUSEMOVE, 0, MAKELPARAM(10, 10));
    ASSERT_EQ(count_of(content, @"exited"), 0);
    ASSERT_EQ(count_of(content, @"moved"), moved + 1);
    ASSERT_EQ(count_of(child, @"exited"), 1);
    ASSERT_DOUBLE_EQ(content->lastPoint.x, 100 + 10 / window.backingScaleFactor, 3);

    /* back to the window, and from the control out of it */
    g_under = top;
    SendMessageW(native, WM_MOUSELEAVE, 0, 0);
    SendMessageW(top, WM_MOUSEMOVE, 0, at(window, 90, 80));
    ASSERT_EQ(count_of(content, @"entered"), 1);
    ASSERT_EQ(count_of(content, @"exited"), 0);
    g_under = native;
    SendMessageW(top, WM_MOUSELEAVE, 0, 0);
    SendMessageW(native, WM_MOUSEMOVE, 0, MAKELPARAM(12, 10));
    g_under = NULL;
    SendMessageW(native, WM_MOUSELEAVE, 0, 0);
    ASSERT_EQ(count_of(content, @"exited"), 1);
    _cr_win32_window_under_pointer = NULL;
    [window close];
}

/* The text of the window's tool tip, "" for none */
static NSString *window_tip_text(_CRWin32Window *peer) {
    if (!peer->tipControl) return @"";
    WCHAR text[256] = { 0 };
    TTTOOLINFOW tool = { 0 };
    tool.cbSize = TTTOOLINFOW_V2_SIZE;
    tool.hwnd = peer->hwnd;
    tool.uId = 1;
    tool.lpszText = text;
    SendMessageW(peer->tipControl, TTM_GETTEXTW, 256, (LPARAM)&tool);
    return [[NSString alloc] initWithCharacters:(const unichar *)text length:wcslen(text)];
}

/* As AppKit: any view has a tool tip; over a view without one the tip of the nearest view around it shows. A native
   control has a tool tip of its own. */
static void test_tool_tips(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    _CRWin32Window *peer = _cr_win32_window_peer(window);
    content.toolTip = @"outer";
    child.toolTip = @"inner";
    SendMessageW(peer->hwnd, WM_MOUSEMOVE, 0, at(window, 30, 20));
    ASSERT_TRUE([window_tip_text(peer) isEqualToString:@"inner"]);
    double scale = window.backingScaleFactor;
    ASSERT_EQ(peer->tipRect.left, (LONG)(20 * scale + 0.5));
    ASSERT_EQ(peer->tipRect.right - peer->tipRect.left, (LONG)(60 * scale + 0.5));
    ASSERT_EQ(peer->tipRect.bottom - peer->tipRect.top, (LONG)(30 * scale + 0.5));
    SendMessageW(peer->hwnd, WM_MOUSEMOVE, 0, at(window, 150, 60));
    ASSERT_TRUE([window_tip_text(peer) isEqualToString:@"outer"]);
    child.toolTip = nil;
    SendMessageW(peer->hwnd, WM_MOUSEMOVE, 0, at(window, 30, 20));
    ASSERT_TRUE([window_tip_text(peer) isEqualToString:@"outer"]);
    content.toolTip = @"";
    SendMessageW(peer->hwnd, WM_MOUSEMOVE, 0, at(window, 31, 20));
    ASSERT_TRUE([window_tip_text(peer) isEqualToString:@""]);
    ASSERT_TRUE(peer->tipText == nil);

    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
    button.frame = NSMakeRect(100, 10, 80, 30);
    [content addSubview:button];
    _CRWin32View *buttonPeer = _cr_win32_view([button _peer]);
    ASSERT_TRUE(buttonPeer->hwnd != NULL);
    button.toolTip = @"press";
    ASSERT_TRUE(buttonPeer->tipControl != NULL);
    ASSERT_EQ(SendMessageW(buttonPeer->tipControl, TTM_GETTOOLCOUNT, 0, 0), 1);
    button.toolTip = nil;
    ASSERT_TRUE(buttonPeer->tipControl == NULL);

    /* a box has another peer after each change between a line and the other types */
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(100, 50, 50, 20)];
    box.toolTip = @"box";
    box.boxType = NSBoxSeparator;
    ASSERT_TRUE([_cr_win32_view([box _peer])->toolTip isEqualToString:@"box"]);
    box.boxType = NSBoxPrimary;
    ASSERT_TRUE([_cr_win32_view([box _peer])->toolTip isEqualToString:@"box"]);
    pump();
}

/* --- Keys and focus --- */

static void test_keys(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    ASSERT_TRUE([window makeFirstResponder:child]);
    hold(0);
    post_key(window, 'A');
    ASSERT_EQ(count_of(child, @"key-down"), 1);
    ASSERT_EQ(count_of(child, @"key-up"), 1);
    ASSERT_STR_EQ(child->lastCharacters.UTF8String, "a");

    hold(VK_SHIFT);
    post_key(window, 'A');
    ASSERT_STR_EQ(child->lastCharacters.UTF8String, "A");
    ASSERT_TRUE(child->lastFlags & NSEventModifierFlagShift);
    hold(0);

    post_key(window, VK_UP);
    ASSERT_EQ(child->lastCharacters.length, 1);
    ASSERT_EQ([child->lastCharacters characterAtIndex:0], 63232);

    hold(VK_CONTROL);
    post_key(window, VK_CONTROL);
    hold(0);
    ASSERT_EQ(count_of(child, @"flags"), 2);
}

@interface CRTestTarget : NSObject {
@public
    int performed;
}
- (void)perform:(id)sender;
@end
@implementation CRTestTarget
- (void)perform:(id)sender { performed++; }
@end

static void test_menu_key_equivalent(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    [window makeFirstResponder:child];
    CRTestTarget *target = [[CRTestTarget alloc] init];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"main"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"File" action:NULL keyEquivalent:@""];
    NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Do" action:@selector(perform:) keyEquivalent:@"k"];
    item.keyEquivalentModifierMask = NSEventModifierFlagControl;
    item.target = target;
    [file addItem:item];
    top.submenu = file;
    [main addItem:top];
    NSApp.mainMenu = main;
    hold(VK_CONTROL);
    post_key(window, 'K');
    hold(0);
    NSApp.mainMenu = nil;
    ASSERT_EQ(target->performed, 1);
    ASSERT_EQ(count_of(child, @"key-down"), 0);
}

static void test_focus_and_tab(void) {
    CRTestView *content, *child;
    NSWindow *window = window_with_child(&content, &child);
    CRTestView *second = new_view(NSMakeRect(100, 10, 60, 30), [NSColor greenColor]);
    second->accepts = YES;
    [content addSubview:second];
    pump();
    [window makeFirstResponder:child];
    /* nobody in the chain takes Tab */
    content->handsKeysOn = YES;
    child->handsKeysOn = YES;
    second->handsKeysOn = YES;
    post_key(window, VK_TAB);
    ASSERT_TRUE(window.firstResponder == second);
    post_key(window, VK_TAB);
    ASSERT_TRUE(window.firstResponder == child);
    hold(VK_SHIFT);
    post_key(window, VK_TAB);
    hold(0);
    ASSERT_TRUE(window.firstResponder == second);
    [second removeFromSuperview];
    ASSERT_TRUE(window.firstResponder == window);
}

/* --- The loop --- */

static void test_run_loop_and_idle(void) {
    __block int order = 0, queued = 0, idle = 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        queued = ++order;
        _crb_app_perform_when_idle(^{
            idle = ++order;
            _crb_app_stop();
        });
    });
    ASSERT_TRUE(!_crb_app_is_running());
    _crb_app_run();
    ASSERT_EQ(queued, 1);
    ASSERT_EQ(idle, 2);
    ASSERT_TRUE(!_crb_app_is_running());
}

/* --- Showing, closing, sheets --- */

@interface CRTestDelegate : NSObject <NSWindowDelegate> {
@public
    BOOL allow;
    int asked, closed;
}
@end
@implementation CRTestDelegate
- (BOOL)windowShouldClose:(NSWindow *)sender {
    asked++;
    return allow;
}
- (void)windowWillClose:(NSNotification *)notification { closed++; }
@end

static void test_show_close_and_sheet(void) {
    NSWindow *window = new_window(200, 100);
    CRTestDelegate *delegate = [[CRTestDelegate alloc] init];
    window.delegate = delegate;
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(window.isVisible);

    NSWindow *sheet = new_window(120, 60);
    __block NSModalResponse code = 0;
    [window beginSheet:sheet completionHandler:^(NSModalResponse returnCode) { code = returnCode; }];
    pump();
    ASSERT_TRUE(sheet.isVisible && !IsWindowEnabled(_cr_win32_window_hwnd(window)));
    ASSERT_TRUE(window.attachedSheet == sheet);
    [window endSheet:sheet returnCode:NSModalResponseOK];
    pump();
    ASSERT_TRUE(!sheet.isVisible && IsWindowEnabled(_cr_win32_window_hwnd(window)));
    ASSERT_EQ(code, NSModalResponseOK);

    post(window, WM_CLOSE, 0, 0);
    pump();
    ASSERT_EQ(delegate->asked, 1);
    ASSERT_TRUE(window.isVisible);
    delegate->allow = YES;
    post(window, WM_CLOSE, 0, 0);
    pump();
    ASSERT_EQ(delegate->closed, 1);
    ASSERT_TRUE(!window.isVisible);
}

static void test_attributed_string_of_a_label(void) {
    NSTextField *label = [NSTextField labelWithString:@""];
    NSColor *red = NSColor.redColor;
    label.attributedStringValue = [[NSAttributedString alloc] initWithString:@"Artist: somebody"
                                                                  attributes:@{ NSForegroundColorAttributeName : red }];
    ASSERT_TRUE([label.stringValue isEqualToString:@"Artist: somebody"]);
    ASSERT_TRUE(label.textColor == red);
    ASSERT_TRUE([label.attributedStringValue.string isEqualToString:@"Artist: somebody"]);
}

/* A non-activating panel is shown above without taking the keys from the key window */
static void test_non_activating_panel(void) {
    NSWindow *window = new_window(200, 100);
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND active = GetActiveWindow();

    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 120, 60)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskNonactivatingPanel
                                                  backing:NSBackingStoreBuffered
                                                    defer:YES];
    panel.floatingPanel = YES;
    panel.releasedWhenClosed = NO;
    [panel orderFrontRegardless];
    pump();
    ASSERT_TRUE(panel.isVisible);
    ASSERT_TRUE(!panel.isKeyWindow);
    ASSERT_TRUE(GetActiveWindow() == active);
    ASSERT_TRUE((GetWindowLongPtrW(_cr_win32_window_hwnd(panel), GWL_EXSTYLE) & WS_EX_TOPMOST) != 0);

    [panel orderOut:nil];
    [window close];
    pump();
}

@interface CRTestNoKeyWindow : NSWindow
@end
@implementation CRTestNoKeyWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

/* A window which cannot become the key one is shown (also by makeKeyAndOrderFront:) without taking the keys, and a
   click does not activate it; it can be activated again when it may. */
static void test_window_which_cannot_become_key(void) {
    NSWindow *window = new_window(200, 100);
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND active = GetActiveWindow();
    ASSERT_TRUE([window canBecomeKeyWindow] && [window canBecomeMainWindow]);

    CRTestNoKeyWindow *other = [[CRTestNoKeyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 120, 60)
                                                                   styleMask:NSWindowStyleMaskTitled
                                                                     backing:NSBackingStoreBuffered
                                                                       defer:YES];
    other.releasedWhenClosed = NO;
    [other makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(other.isVisible);
    ASSERT_TRUE(!other.isKeyWindow);
    ASSERT_TRUE(GetActiveWindow() == active);
    ASSERT_TRUE((GetWindowLongPtrW(_cr_win32_window_hwnd(other), GWL_EXSTYLE) & WS_EX_NOACTIVATE) != 0);
    ASSERT_TRUE((GetWindowLongPtrW(_cr_win32_window_hwnd(window), GWL_EXSTYLE) & WS_EX_NOACTIVATE) == 0);

    [other orderOut:nil];
    [window close];
    pump();
}

/* --- Alerts --- */

/* Clicks a button of the alert once its dialog is there */
static void answer_alert(int button, BOOL toggle) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        HWND dialog = _cr_win32_alert_window();
        if (!dialog) {
            answer_alert(button, toggle);
            return;
        }
        if (toggle) PostMessageW(dialog, TDM_CLICK_VERIFICATION, TRUE, FALSE);
        PostMessageW(dialog, TDM_CLICK_BUTTON, (WPARAM)(100 + button), 0);
    });
}

static void test_alert(void) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"A question";
    alert.informativeText = @"With a text under it";
    [alert addButtonWithTitle:@"Yes"];
    [alert addButtonWithTitle:@"No"];
    alert.showsSuppressionButton = YES;
    ASSERT_EQ(alert.suppressionButton.state, NSControlStateValueOff);
    answer_alert(1, YES);
    ASSERT_EQ([alert runModal], NSAlertSecondButtonReturn);
    ASSERT_EQ(alert.suppressionButton.state, NSControlStateValueOn);
    ASSERT_TRUE(_cr_win32_alert_window() == NULL);

    /* a sheet of a task dialog is a modal dialog over the window */
    NSWindow *owner = new_window(200, 100);
    [owner makeKeyAndOrderFront:nil];
    __block NSModalResponse code = 0;
    answer_alert(0, NO);
    [alert beginSheetModalForWindow:owner completionHandler:^(NSModalResponse returnCode) { code = returnCode; }];
    ASSERT_EQ(code, NSAlertFirstButtonReturn);
    [owner close];
}

/* --- A picture of a window --- */

static void test_window_picture(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    NSWindow *window = new_window(360, 200);
    window.title = @"Custom drawRect:";
    CRTestView *content = new_view(NSMakeRect(0, 0, 360, 200), [NSColor whiteColor]);
    window.contentView = content;
    CRTestView *red = new_view(NSMakeRect(24, 24, 140, 90), [NSColor redColor]);
    CRTestView *blue = new_view(NSMakeRect(196, 80, 140, 90), [NSColor blueColor]);
    blue->flipped = YES;
    [content addSubview:red];
    [content addSubview:blue];
    [window makeKeyAndOrderFront:nil];
    _CRPlatformPumpMainLoop(500);

    HWND hwnd = _cr_win32_window_hwnd(window);
    RECT client, outer;
    POINT origin = { 0, 0 };
    GetClientRect(hwnd, &client);
    GetWindowRect(hwnd, &outer);
    ClientToScreen(hwnd, &origin);
    CGContextRef shot = CGBitmapContextCreateARGB32((size_t)client.right, (size_t)client.bottom);
    CGImageRef image = CGBitmapContextCreateImage(shot);
    HDC memory = CreateCompatibleDC(NULL);
    HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(image));
    HDC dc = GetWindowDC(hwnd);
    WINBOOL copied = BitBlt(memory, 0, 0, client.right, client.bottom, dc, origin.x - outer.left,
                            origin.y - outer.top, SRCCOPY);
    ReleaseDC(hwnd, dc);
    GdiFlush();
    SelectObject(memory, old);
    DeleteDC(memory);
    /* GDI leaves the alpha at 0 */
    size_t stride;
    unsigned char *pixels = _cr_image_pixels(image, &stride);
    for (int y = 0; y < client.bottom; y++) {
        for (int x = 0; x < client.right; x++) pixels[(size_t)y * stride + (size_t)x * 4 + 3] = 255;
    }
    uint32_t inRed = window_px(image, window, 80, 60);
    NSData *data = png_data(image);
    NSString *path = [NSString stringWithFormat:@"%s/window.png", folder];
    FILE *file = fopen(path.UTF8String, "wb");
    if (file) {
        fwrite(data.bytes, 1, data.length, file);
        fclose(file);
    }
    CGImageRelease(image);
    CGContextRelease(shot);
    [window close];
    ASSERT_TRUE(copied && file != NULL);
    ASSERT_EQ(inRed, 0xFFFF0000);
}

void run_win32_window_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_window_creation);
    RUN_TEST(test_window_destroyed_with_its_owner);
    RUN_TEST(test_layout_frames_and_autoresizing);
    RUN_TEST(test_grown_window_shows_its_background);
    RUN_TEST(test_layout_measures_a_nested_view_a_few_times);
    RUN_TEST(test_layout_constraints);
    RUN_TEST(test_smallest_size_with_a_line_of_text);
    RUN_TEST(test_smallest_size_with_a_menu_bar);
    RUN_TEST(test_appearance_repaints_the_windows);
    RUN_TEST(test_hit_testing);
    RUN_TEST(test_draw_rect_into_the_back_buffer);
    RUN_TEST(test_draw_rect_shows_a_pixel_buffer);
    RUN_TEST(test_mouse_clicks_and_drags);
    RUN_TEST(test_mouse_tracking_loop);
    RUN_TEST(test_mouse_motion_wheel_and_cursor);
    RUN_TEST(test_mouse_tracking_goes_on_over_a_native_control);
    RUN_TEST(test_tool_tips);
    RUN_TEST(test_keys);
    RUN_TEST(test_menu_key_equivalent);
    RUN_TEST(test_focus_and_tab);
    RUN_TEST(test_run_loop_and_idle);
    RUN_TEST(test_show_close_and_sheet);
    RUN_TEST(test_non_activating_panel);
    RUN_TEST(test_window_which_cannot_become_key);
    RUN_TEST(test_attributed_string_of_a_label);
    RUN_TEST(test_alert);
    RUN_TEST(test_window_picture);
}

#endif /* _WIN32 */
