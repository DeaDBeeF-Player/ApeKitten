/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Popovers of the Win32 backend, operated with messages posted to their windows. The geometry and the behaviour are
 * those measured on macOS.
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "test_harness.h"
#import <objc/runtime.h>
#undef interface

#include "win32/quiet_pump.h"

static void pump(void) {
    cr_test_pump_until_quiet(50);
}

@interface CRPopoverLog : NSObject <NSPopoverDelegate> {
@public
    NSMutableString *log;
    BOOL refuse;
}
@end

@implementation CRPopoverLog
- (BOOL)popoverShouldClose:(NSPopover *)popover {
    (void)popover;
    [log appendString:@"should;"];
    return !refuse;
}
- (void)popoverWillShow:(NSNotification *)n { [log appendString:[n.object isShown] ? @"willShow!;" : @"willShow;"]; }
- (void)popoverDidShow:(NSNotification *)n { (void)n; [log appendString:@"didShow;"]; }
- (void)popoverWillClose:(NSNotification *)n { [log appendString:[n.object isShown] ? @"willClose;" : @"willClose!;"]; }
- (void)popoverDidClose:(NSNotification *)n { [log appendString:[n.object isShown] ? @"didClose!;" : @"didClose;"]; }
@end

@interface CRPopoverController : NSViewController {
@public
    NSMutableString *log;
}
@end

@implementation CRPopoverController
- (void)viewWillAppear { [log appendString:self.view.window ? @"viewWillAppear;" : @"viewWillAppear!;"]; }
- (void)viewDidAppear { [log appendString:@"viewDidAppear;"]; }
- (void)viewWillDisappear { [log appendString:@"viewWillDisappear;"]; }
- (void)viewDidDisappear { [log appendString:@"viewDidDisappear;"]; }
@end

@interface CRPopoverView : NSView {
@public
    int downs, keys;
}
@end

@implementation CRPopoverView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)mouseDown:(NSEvent *)event { (void)event; downs++; }
- (void)keyDown:(NSEvent *)event { keys++; [super keyDown:event]; }
@end

@interface CRPopoverTarget : NSObject {
@public
    int ok, cancel;
    __unsafe_unretained NSPopover *popover;
}
- (void)ok:(id)sender;
- (void)cancel:(id)sender;
@end

@implementation CRPopoverTarget
- (void)ok:(id)sender { (void)sender; ok++; }
- (void)cancel:(id)sender { (void)sender; cancel++; [popover close]; }
@end

#define OPENED "willShow;viewWillAppear;viewDidAppear;didShow;"
#define CLOSED "willClose;viewWillDisappear;viewDidDisappear;didClose;"

#define ASSERT_LOG(fixture, expected) do { \
    ASSERT_STR_EQ((fixture).delegate->log.UTF8String, expected); \
    [(fixture).delegate->log setString:@""]; \
} while (0)

typedef struct {
    NSWindow *window;
    CRPopoverView *view;
    CRPopoverView *content;
    CRPopoverController *controller;
    NSPopover *popover;
    CRPopoverLog *delegate;
} Fixture;

/* The rect the popovers of the tests point at, in a view of 300 x 200 */
#define RECT_AT NSMakeRect(140, 60, 20, 20)

/* A window in the middle of the screen, with room around it */
static Fixture fixture(NSPopoverBehavior behavior) {
    Fixture f;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    f.view = [[CRPopoverView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    f.window.contentView = f.view;
    [f.window makeKeyAndOrderFront:nil];
    SetWindowPos(_cr_win32_window_hwnd(f.window), NULL, 300, 300, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
    pump();
    f.content = [[CRPopoverView alloc] initWithFrame:NSMakeRect(0, 0, 120, 60)];
    f.delegate = [[CRPopoverLog alloc] init];
    f.delegate->log = [NSMutableString string];
    f.controller = [[CRPopoverController alloc] init];
    f.controller->log = f.delegate->log;
    f.controller.view = f.content;
    f.popover = [NSPopover new];
    f.popover.contentViewController = f.controller;
    f.popover.behavior = behavior;
    f.popover.delegate = f.delegate;
    return f;
}

static void show(Fixture f) {
    [f.popover showRelativeToRect:RECT_AT ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump();
}

static void done(Fixture f) {
    [f.popover close];
    [f.window orderOut:nil];
    pump();
}

static NSRect on_screen(NSView *view, NSRect rect) {
    return [view.window convertRectToScreen:[view convertRect:rect toView:nil]];
}

static HWND popover_hwnd(Fixture f) {
    return f.content.window ? _cr_win32_window_hwnd(f.content.window) : NULL;
}

/* A primary click at a point of a view, posted to its window */
static void click(NSView *view, double x, double y) {
    HWND hwnd = _cr_win32_window_hwnd(view.window);
    NSPoint p = [view convertPoint:NSMakePoint(x, y) toView:nil];
    double scale = GetDpiForWindow(hwnd) / 96.0;
    RECT client;
    GetClientRect(hwnd, &client);
    LPARAM at = MAKELPARAM((int)(p.x * scale), client.bottom - (int)(p.y * scale));
    PostMessageW(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, at);
    PostMessageW(hwnd, WM_LBUTTONUP, 0, at);
    pump();
}

static void key(HWND hwnd, int virtualKey) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW((UINT)virtualKey, MAPVK_VK_TO_VSC) << 16);
    PostMessageW(hwnd, WM_KEYDOWN, (WPARAM)virtualKey, lparam);
    PostMessageW(hwnd, WM_KEYUP, (WPARAM)virtualKey, lparam | (LPARAM)0xC0000000);
    pump();
}

static void test_popover_delegate_and_appearance(void) {
    Fixture f = fixture(NSPopoverBehaviorTransient);
    ASSERT_TRUE(!f.popover.shown && f.popover.animates);
    ASSERT_TRUE(NSEqualSizes(f.popover.contentSize, NSZeroSize));
    show(f);
    ASSERT_TRUE(f.popover.shown);
    ASSERT_LOG(f, OPENED);
    ASSERT_TRUE(NSEqualSizes(f.popover.contentSize, NSMakeSize(120, 60)));
    /* showing it again only moves it */
    show(f);
    ASSERT_LOG(f, "");
    f.delegate->refuse = YES;
    [f.popover performClose:nil];
    ASSERT_TRUE(f.popover.shown);
    ASSERT_LOG(f, "should;");
    f.delegate->refuse = NO;
    [f.popover performClose:nil];
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_LOG(f, "should;" CLOSED);
    ASSERT_TRUE(!IsWindowVisible(popover_hwnd(f)));
    [f.popover close];
    [f.popover performClose:nil];
    ASSERT_LOG(f, "");
    /* close asks nobody */
    show(f);
    [f.delegate->log setString:@""];
    [f.popover close];
    ASSERT_LOG(f, CLOSED);
    done(f);
}

static void test_popover_window(void) {
    Fixture f = fixture(NSPopoverBehaviorTransient);
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.frame = NSMakeRect(10, 10, 90, 24);
    [f.content addSubview:field];
    show(f);
    HWND hwnd = popover_hwnd(f), owner = _cr_win32_window_hwnd(f.window);
    ASSERT_TRUE(hwnd && hwnd != owner && f.content.window != f.window);
    ASSERT_TRUE(GetWindow(hwnd, GW_OWNER) == owner);
    ASSERT_TRUE((GetWindowLongPtrW(hwnd, GWL_STYLE) & (WS_POPUP | WS_CAPTION)) == WS_POPUP);
    ASSERT_TRUE(IsWindowVisible(hwnd));
    /* it has the keyboard, the content view which takes it is the first responder (as on macOS), and the window of
       the view stays the main one */
    ASSERT_TRUE(GetActiveWindow() == hwnd);
    ASSERT_TRUE(f.content.window.firstResponder == f.content);
    ASSERT_TRUE(NSApp.mainWindow == f.window && f.window.isMainWindow && !f.content.window.isMainWindow);
    /* typing */
    [f.content.window makeFirstResponder:field];
    key(GetFocus(), 'A');
    ASSERT_STR_EQ(field.stringValue.UTF8String, "a");
    [f.popover close];
    ASSERT_TRUE(!IsWindowVisible(hwnd) && GetActiveWindow() == owner);
    /* one the application defines does not take the keyboard */
    f.popover.behavior = NSPopoverBehaviorApplicationDefined;
    show(f);
    ASSERT_TRUE(IsWindowVisible(popover_hwnd(f)) && GetActiveWindow() == owner);
    done(f);
}

static void test_popover_placement(void) {
    Fixture f = fixture(NSPopoverBehaviorApplicationDefined);
    f.popover.animates = NO;
    NSRect r = on_screen(f.view, RECT_AT);
    NSRectEdge edges[] = { NSRectEdgeMaxY, NSRectEdgeMinY, NSRectEdgeMinX, NSRectEdgeMaxX };
    for (int i = 0; i < 4; i++) {
        [f.popover showRelativeToRect:RECT_AT ofView:f.view preferredEdge:edges[i]];
        pump();
        NSRect c = on_screen(f.content, f.content.bounds);
        ASSERT_TRUE(NSEqualSizes(c.size, NSMakeSize(120, 60)));
        switch (edges[i]) {
        case NSRectEdgeMaxY: ASSERT_DOUBLE_EQ(c.origin.y - NSMaxY(r), 13, 1); break;
        case NSRectEdgeMinY: ASSERT_DOUBLE_EQ(NSMinY(r) - NSMaxY(c), 13, 1); break;
        case NSRectEdgeMinX: ASSERT_DOUBLE_EQ(NSMinX(r) - NSMaxX(c), 13, 1); break;
        case NSRectEdgeMaxX: ASSERT_DOUBLE_EQ(c.origin.x - NSMaxX(r), 13, 1); break;
        }
        if (edges[i] == NSRectEdgeMaxY || edges[i] == NSRectEdgeMinY) {
            ASSERT_DOUBLE_EQ(NSMidX(c), NSMidX(r), 1);
        } else {
            ASSERT_DOUBLE_EQ(NSMidY(c), NSMidY(r), 1);
        }
    }

    /* at the top left of the screen there is no room above or left: the opposite side, and inside the screen */
    RECT work;
    SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
    SetWindowPos(_cr_win32_window_hwnd(f.window), NULL, work.left - 8, work.top, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
    pump();
    NSRect corner = NSMakeRect(0, 190, 10, 10);
    [f.popover showRelativeToRect:corner ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump();
    r = on_screen(f.view, corner);
    NSRect c = on_screen(f.content, f.content.bounds);
    double scale = GetDpiForWindow(popover_hwnd(f)) / 96.0;
    ASSERT_TRUE(NSMaxY(c) <= NSMinY(r));
    RECT window;
    GetWindowRect(popover_hwnd(f), &window);
    ASSERT_TRUE(window.left >= work.left && window.top >= work.top);
    ASSERT_DOUBLE_EQ(window.left, work.left + 12 * scale, 2);
    [f.popover showRelativeToRect:corner ofView:f.view preferredEdge:NSRectEdgeMinX];
    pump();
    c = on_screen(f.content, f.content.bounds);
    ASSERT_TRUE(c.origin.x >= NSMaxX(on_screen(f.view, corner)));
    done(f);
}

static void test_popover_size_and_rect(void) {
    Fixture f = fixture(NSPopoverBehaviorApplicationDefined);
    [f.popover showRelativeToRect:NSZeroRect ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump();
    ASSERT_TRUE(NSEqualRects(f.popover.positioningRect, f.view.bounds));
    NSRect c = on_screen(f.content, f.content.bounds);
    ASSERT_DOUBLE_EQ(c.origin.y - NSMaxY(on_screen(f.view, f.view.bounds)), 13, 1);

    f.popover.contentSize = NSMakeSize(200, 90);
    pump();
    ASSERT_TRUE(NSEqualSizes(f.content.frame.size, NSMakeSize(200, 90)));
    f.popover.positioningRect = RECT_AT;
    pump();
    c = on_screen(f.content, f.content.bounds);
    ASSERT_DOUBLE_EQ(c.origin.y - NSMaxY(on_screen(f.view, RECT_AT)), 13, 1);
    ASSERT_DOUBLE_EQ(NSMidX(c), NSMidX(on_screen(f.view, RECT_AT)), 1);
    [f.popover close];

    /* a content whose size is that of its constraints */
    NSView *box = [[NSView alloc] initWithFrame:NSZeroRect];
    NSView *inner = [[NSView alloc] initWithFrame:NSZeroRect];
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:8],
        [inner.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-8],
        [inner.topAnchor constraintEqualToAnchor:box.topAnchor constant:8],
        [inner.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-8],
        [inner.widthAnchor constraintEqualToConstant:203],
        [inner.heightAnchor constraintEqualToConstant:40],
    ]];
    NSViewController *controller = [NSViewController new];
    controller.view = box;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    [popover showRelativeToRect:RECT_AT ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump();
    ASSERT_TRUE(NSEqualSizes(popover.contentSize, NSMakeSize(219, 56)));
    ASSERT_TRUE(NSEqualSizes(inner.frame.size, NSMakeSize(203, 40)));
    [popover close];
    done(f);
}

/* The popover of an Auto Layout content follows its fitting size while it is shown: a constraint changes (and the
   label of the rename content, in suite popover_fit), the content, its window and the arrow side stay
   anchored to the rect, and it stays inside the work area */
static void test_popover_follows_the_fitting_size(void) {
    Fixture f = fixture(NSPopoverBehaviorApplicationDefined);
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    NSView *inner = [[NSView alloc] initWithFrame:NSZeroRect];
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:inner];
    NSLayoutConstraint *width = [inner.widthAnchor constraintEqualToConstant:203];
    NSLayoutConstraint *height = [inner.heightAnchor constraintEqualToConstant:40];
    [NSLayoutConstraint activateConstraints:@[
        [inner.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:8],
        [inner.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-8],
        [inner.topAnchor constraintEqualToAnchor:box.topAnchor constant:8],
        [inner.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-8],
        width, height,
    ]];
    NSViewController *controller = [NSViewController new];
    controller.view = box;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    [popover showRelativeToRect:RECT_AT ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump();
    ASSERT_TRUE(NSEqualSizes(box.frame.size, NSMakeSize(219, 56)));
    NSRect before = on_screen(box, box.bounds);
    NSRect rect = on_screen(f.view, RECT_AT);

    width.constant = 303;
    height.constant = 70;
    pump();
    ASSERT_TRUE(NSEqualSizes(box.frame.size, NSMakeSize(319, 86)));
    ASSERT_TRUE(NSEqualSizes(inner.frame.size, NSMakeSize(303, 70)));
    ASSERT_TRUE(NSEqualSizes(popover.contentSize, NSMakeSize(319, 86)));
    NSRect grown = on_screen(box, box.bounds);
    ASSERT_DOUBLE_EQ(grown.size.width, 319, 0.5);
    ASSERT_DOUBLE_EQ(grown.size.height, 86, 0.5);
    ASSERT_DOUBLE_EQ(grown.origin.y - NSMaxY(rect), 13, 1); /* the same edge of the same rect */
    ASSERT_DOUBLE_EQ(NSMidX(grown), NSMidX(rect), 1);
    ASSERT_DOUBLE_EQ(NSMidX(grown), NSMidX(before), 1);

    width.constant = 203;
    height.constant = 40;
    pump();
    ASSERT_TRUE(NSEqualSizes(box.frame.size, NSMakeSize(219, 56)));
    ASSERT_TRUE(NSEqualSizes(popover.contentSize, NSMakeSize(219, 56)));
    [popover close];
    done(f);
}

static void test_popover_outside_press(void) {
    Fixture f = fixture(NSPopoverBehaviorTransient);
    show(f);
    [f.delegate->log setString:@""];
    click(f.content, 5, 5);
    ASSERT_TRUE(f.popover.shown);
    ASSERT_EQ(f.content->downs, 1);
    /* a press outside closes it, asking the delegate, and goes on to where it was going */
    f.delegate->refuse = YES;
    click(f.view, 10, 10);
    ASSERT_TRUE(f.popover.shown);
    ASSERT_LOG(f, "should;");
    ASSERT_EQ(f.view->downs, 1);
    f.delegate->refuse = NO;
    click(f.view, 10, 10);
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_LOG(f, "should;" CLOSED);
    ASSERT_EQ(f.view->downs, 2);

    /* one the application defines stays */
    f.popover.behavior = NSPopoverBehaviorApplicationDefined;
    show(f);
    click(f.view, 10, 10);
    ASSERT_TRUE(f.popover.shown);
    [f.popover close];

    /* a semitransient one: a press in the window of the positioning view, not in another one */
    f.popover.behavior = NSPopoverBehaviorSemitransient;
    Fixture other = fixture(NSPopoverBehaviorApplicationDefined);
    SetWindowPos(_cr_win32_window_hwnd(other.window), NULL, 700, 300, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
    [f.window makeKeyAndOrderFront:nil];
    pump();
    show(f);
    click(other.view, 10, 10);
    ASSERT_TRUE(f.popover.shown);
    click(f.view, 10, 10);
    ASSERT_TRUE(!f.popover.shown);
    /* a transient one is closed by a press in another window too, and when the application is left */
    f.popover.behavior = NSPopoverBehaviorTransient;
    show(f);
    click(other.view, 10, 10);
    ASSERT_TRUE(!f.popover.shown);
    show(f);
    SendMessageW(popover_hwnd(f), WM_ACTIVATEAPP, FALSE, 0);
    pump();
    ASSERT_TRUE(!f.popover.shown);
    done(other);
    done(f);
}

static void test_popover_in_a_popover(void) {
    Fixture f = fixture(NSPopoverBehaviorTransient);
    show(f);
    CRPopoverView *content = [[CRPopoverView alloc] initWithFrame:NSMakeRect(0, 0, 80, 40)];
    NSViewController *controller = [NSViewController new];
    controller.view = content;
    NSPopover *inner = [NSPopover new];
    inner.contentViewController = controller;
    inner.behavior = NSPopoverBehaviorTransient;
    [inner showRelativeToRect:NSZeroRect ofView:f.content preferredEdge:NSRectEdgeMaxY];
    pump();
    ASSERT_TRUE(inner.shown && GetWindow(_cr_win32_window_hwnd(content.window), GW_OWNER) == popover_hwnd(f));
    click(content, 5, 5);
    ASSERT_TRUE(inner.shown && f.popover.shown);
    click(f.content, 5, 5);
    ASSERT_TRUE(!inner.shown && f.popover.shown);
    [inner showRelativeToRect:NSZeroRect ofView:f.content preferredEdge:NSRectEdgeMaxY];
    pump();
    click(f.view, 10, 10);
    ASSERT_TRUE(!inner.shown && !f.popover.shown);
    done(f);
}

static void test_popover_escape_and_return(void) {
    NSPopoverBehavior behaviors[] = { NSPopoverBehaviorTransient, NSPopoverBehaviorSemitransient,
                                      NSPopoverBehaviorApplicationDefined };
    for (int i = 0; i < 3; i++) {
        BOOL closes = behaviors[i] != NSPopoverBehaviorApplicationDefined;
        Fixture f = fixture(behaviors[i]);
        /* a view which passes the key on */
        show(f);
        if (!closes) click(f.content, 5, 5);
        [f.content.window makeFirstResponder:f.content];
        [f.delegate->log setString:@""];
        key(popover_hwnd(f), VK_ESCAPE);
        ASSERT_EQ(f.content->keys, 1);
        ASSERT_TRUE(f.popover.shown == !closes);
        ASSERT_LOG(f, closes ? "should;" CLOSED : "");
        /* a text field */
        NSTextField *field = [NSTextField textFieldWithString:@"x"];
        field.frame = NSMakeRect(10, 10, 90, 24);
        [f.content addSubview:field];
        show(f);
        if (!closes) click(f.content, 5, 50);
        [f.content.window makeFirstResponder:field];
        key(GetFocus(), VK_ESCAPE);
        ASSERT_TRUE(f.popover.shown == !closes);
        done(f);
    }

    /* the buttons of the content with Return and Escape as their key equivalents */
    Fixture f = fixture(NSPopoverBehaviorTransient);
    CRPopoverTarget *target = [[CRPopoverTarget alloc] init];
    target->popover = f.popover;
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.frame = NSMakeRect(10, 10, 90, 24);
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:target action:@selector(ok:)];
    ok.keyEquivalent = @"\r";
    ok.frame = NSMakeRect(10, 40, 50, 20);
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:target action:@selector(cancel:)];
    cancel.keyEquivalent = @"\033";
    cancel.frame = NSMakeRect(65, 40, 50, 20);
    [f.content addSubview:field];
    [f.content addSubview:ok];
    [f.content addSubview:cancel];
    show(f);
    key(GetFocus(), VK_RETURN);
    ASSERT_EQ(target->ok, 1);
    ASSERT_TRUE(f.popover.shown);
    [f.delegate->log setString:@""];
    key(GetFocus(), VK_ESCAPE);
    ASSERT_EQ(target->cancel, 1);
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_LOG(f, CLOSED); /* the button's action closed it: the delegate is not asked */
    done(f);
}

/* Return in a text field of the popover (a rename popover): the default button has it, unless the field has an
   action of its own */
@interface CRPopoverFieldTarget : NSObject {
@public
    int action;
}
- (void)fieldAction:(id)sender;
@end
@implementation CRPopoverFieldTarget
- (void)fieldAction:(id)sender { (void)sender; action++; }
@end

static void test_popover_return_in_a_text_field(void) {
    Fixture f = fixture(NSPopoverBehaviorTransient);
    CRPopoverTarget *target = [[CRPopoverTarget alloc] init];
    target->popover = f.popover;
    CRPopoverFieldTarget *fieldTarget = [[CRPopoverFieldTarget alloc] init];
    NSTextField *field = [NSTextField textFieldWithString:@"Default"];
    field.frame = NSMakeRect(10, 10, 90, 24);
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:target action:@selector(ok:)];
    ok.keyEquivalent = @"\r";
    ok.frame = NSMakeRect(10, 40, 50, 20);
    [f.content addSubview:field];
    [f.content addSubview:ok];
    show(f);
    [f.content.window makeFirstResponder:field];
    pump();
    key(GetFocus(), VK_RETURN);
    ASSERT_EQ(target->ok, 1);
    ASSERT_TRUE(f.popover.shown);
    /* a field with an action of its own sends it */
    field.target = fieldTarget;
    field.action = @selector(fieldAction:);
    key(GetFocus(), VK_RETURN);
    ASSERT_EQ(fieldTarget->action, 1);
    ASSERT_EQ(target->ok, 1);
    done(f);
}

static void test_popover_follows_its_view(void) {
    Fixture f = fixture(NSPopoverBehaviorApplicationDefined);
    show(f);
    [f.delegate->log setString:@""];
    HWND owner = _cr_win32_window_hwnd(f.window);
    SetWindowPos(owner, NULL, 380, 350, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
    pump();
    NSRect c = on_screen(f.content, f.content.bounds), r = on_screen(f.view, RECT_AT);
    ASSERT_DOUBLE_EQ(c.origin.y - NSMaxY(r), 13, 1);
    ASSERT_DOUBLE_EQ(NSMidX(c), NSMidX(r), 1);
    [f.window setContentSize:NSMakeSize(300, 260)];
    pump();
    c = on_screen(f.content, f.content.bounds);
    ASSERT_DOUBLE_EQ(c.origin.y - NSMaxY(on_screen(f.view, RECT_AT)), 13, 1);

    /* hidden with its window, it comes back with it, and stays shown */
    HWND hwnd = popover_hwnd(f);
    [f.window orderOut:nil];
    pump();
    ASSERT_TRUE(f.popover.shown && !IsWindowVisible(hwnd));
    ASSERT_LOG(f, "viewWillDisappear;viewDidDisappear;");
    [f.window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(f.popover.shown && IsWindowVisible(hwnd));
    ASSERT_LOG(f, "viewWillAppear;viewDidAppear;");

    /* it closes when the positioning view leaves the window */
    NSView *anchor = [[NSView alloc] initWithFrame:NSMakeRect(100, 100, 50, 50)];
    [f.view addSubview:anchor];
    [f.popover close];
    [f.popover showRelativeToRect:NSZeroRect ofView:anchor preferredEdge:NSRectEdgeMaxY];
    pump();
    ASSERT_TRUE(f.popover.shown);
    [f.delegate->log setString:@""];
    [anchor removeFromSuperview];
    pump();
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_LOG(f, "should;" CLOSED);

    /* a view which is in no window shows nothing */
    [f.popover showRelativeToRect:NSZeroRect ofView:anchor preferredEdge:NSRectEdgeMaxY];
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_LOG(f, "");
    done(f);
}

/* Where the view keeps the object it does not retain under this name */
static void *unretained_in(id object, const char *name) {
    unsigned int count = 0;
    Ivar *ivars = class_copyIvarList(object_getClass(object), &count);
    void *held = (void *)-1;
    for (unsigned int i = 0; i < count; i++) {
        if (strcmp(ivar_getName(ivars[i]), name) == 0) {
            held = *(void **)((char *)(__bridge void *)object + ivar_getOffset(ivars[i]));
        }
    }
    free(ivars);
    return held;
}

/* The window of a popover which was replaced (another positioning view) may live on: the program, or an autorelease
   pool, still has it. The layout which the leaving content asked for there must not reach the popover, which is freed. */
static void test_popover_replaced_window_forgets_it(void) {
    Fixture f = fixture(NSPopoverBehaviorApplicationDefined);
    show(f);
    NSWindow *old = f.content.window;
    NSView *bubble = old.contentView;
    ASSERT_TRUE(unretained_in(bubble, "popover") != NULL && unretained_in(bubble, "popover") != (void *)-1);
    NSView *anchor = [[NSView alloc] initWithFrame:NSMakeRect(100, 100, 50, 50)];
    [f.view addSubview:anchor];
    [f.popover close];
    [f.popover showRelativeToRect:NSZeroRect ofView:anchor preferredEdge:NSRectEdgeMaxY];
    ASSERT_TRUE(f.content.window != old);
    ASSERT_TRUE(unretained_in(bubble, "popover") == NULL);
    pump(); /* the layout of the old window */
    ASSERT_TRUE(f.popover.shown);
    done(f);
}

static void test_popover_life(void) {
    __weak NSPopover *released;
    Fixture f = fixture(NSPopoverBehaviorTransient);
    HWND hwnd;
    BOOL stayed;
    @autoreleasepool {
        @autoreleasepool {
            NSPopover *popover = [NSPopover new];
            popover.contentViewController = f.controller;
            [popover showRelativeToRect:RECT_AT ofView:f.view preferredEdge:NSRectEdgeMaxY];
            released = popover;
            hwnd = popover_hwnd(f);
        }
        /* the shown popover stays when the program lets go of it, and goes once it is closed */
        pump();
        stayed = released != nil && released.shown && IsWindowVisible(hwnd);
        [released close];
        pump();
    }
    ASSERT_TRUE(stayed);
    ASSERT_TRUE(released == nil);
    ASSERT_TRUE(!IsWindow(hwnd));
    /* a shown popover goes with its window */
    @autoreleasepool {
        show(f);
        hwnd = popover_hwnd(f);
        [f.delegate->log setString:@""];
        DestroyWindow(_cr_win32_window_hwnd(f.window));
        pump();
    }
    ASSERT_TRUE(!f.popover.shown && !IsWindow(hwnd));
    ASSERT_LOG(f, CLOSED);
}

void run_win32_popover_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_popover_delegate_and_appearance);
    RUN_TEST(test_popover_window);
    RUN_TEST(test_popover_placement);
    RUN_TEST(test_popover_size_and_rect);
    RUN_TEST(test_popover_follows_the_fitting_size);
    RUN_TEST(test_popover_outside_press);
    RUN_TEST(test_popover_in_a_popover);
    RUN_TEST(test_popover_escape_and_return);
    RUN_TEST(test_popover_return_in_a_text_field);
    RUN_TEST(test_popover_follows_its_view);
    RUN_TEST(test_popover_replaced_window_forgets_it);
    RUN_TEST(test_popover_life);
}

#endif /* _WIN32 */
