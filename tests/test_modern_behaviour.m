/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * How the menus which ApeKitten draws itself behave (_CRModernMenuTracker.h): one test for each rule. There is no window
 * and no clock: the time is a number (milliseconds here), and what the tracker tells its delegate is written into a log,
 * which the tests compare. The changes of the highlight are not in the log, they are read from the state.
 * Suite "modern_behaviour" ("modernbehaviour" on GTK).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRModernMenuTracker.h"
#import "../ApeKitten/AppKit/_CREvents.h"
#import "../ApeKitten/AppKit/_CRMenus.h"
#include <math.h>

#define LEFT_BUTTON CRButtonPrimary
#define RIGHT_BUTTON CRButtonSecondary
#define KEY_F10 (CRKeyF1 + 9)
#define ALT NSEventModifierFlagOption
#define CTRL NSEventModifierFlagControl
#define SHIFT NSEventModifierFlagShift

static const _CRModernMenuOptions kOptions = { _CRModernMenuStyleShadow, 0, 0, 0 };

/* --- The delegate: does what the code with the windows does, and writes it down --- */

@interface BehaviourLog : NSObject <_CRModernMenuTrackerDelegate, NSMenuDelegate>
@property (nonatomic, strong) _CRModernMenuTracker *tracker;
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@property (nonatomic, assign) double now; /* ms */
@property (nonatomic, assign) BOOL refusesInput, refusesWindows, takesKeys;
@property (nonatomic, assign) int stateChanges, barChanges, ends;
@property (nonatomic, assign) CGFloat room;             /* places each menu with at most this height; 0: tells no place */
@property (nonatomic, strong) NSMenuItem *shortcutItem; /* of any shortcut which is looked for */
@property (nonatomic, copy) void (^whenOpening)(void);
@property (nonatomic, copy) void (^whenPerforming)(void);
@end

@implementation BehaviourLog
- (void)add:(NSString *)line { [self.log addObject:line]; }

/* As a delegate of the menus */
- (void)menuNeedsUpdate:(NSMenu *)menu { [self add:[@"update " stringByAppendingString:menu.title]]; }
- (void)menuWillOpen:(NSMenu *)menu { [self add:[@"will " stringByAppendingString:menu.title]]; }
- (void)menuDidClose:(NSMenu *)menu { [self add:[@"did " stringByAppendingString:menu.title]]; }

- (BOOL)trackerWillBegin:(_CRModernMenuTracker *)tracker {
    (void)tracker;
    if (self.refusesInput) return NO;
    [self add:@"begin"];
    return YES;
}
- (void)tracker:(_CRModernMenuTracker *)tracker didEnd:(_CRModernMenuEnd)reason passPressOn:(BOOL)passPressOn {
    (void)tracker;
    NSArray<NSString *> *names = @[ @"performed", @"escape", @"press", @"bar", @"menukey", @"notopened", @"outside" ];
    self.ends++;
    [self add:[NSString stringWithFormat:@"end %@%@", names[(NSUInteger)reason], passPressOn ? @" pass" : @""]];
}
- (_CRModernMenuLayout *)layoutOf:(NSMenu *)menu {
    return [[_CRModernMenuLayout alloc] initWithRows:[_CRModernMenuRow rowsOfMenu:menu contextView:nil askDelegate:YES]
                                             options:kOptions];
}
- (_CRModernMenuLayout *)tracker:(_CRModernMenuTracker *)tracker layoutOfBarItem:(NSInteger)item {
    NSMenuItem *menuItem = tracker.barLayout.items[(NSUInteger)item].item;
    if (menuItem) return [self layoutOf:menuItem.submenu];
    return [[_CRModernMenuLayout alloc] initWithRows:tracker.barLayout.overflowRows options:kOptions];
}
- (_CRModernMenuLayout *)tracker:(_CRModernMenuTracker *)tracker layoutOfSubmenuOfRow:(NSInteger)row atLevel:(NSInteger)level {
    return [self layoutOf:tracker.menus[(NSUInteger)level].layout.rows[(NSUInteger)row].item.submenu];
}
- (void)tracker:(_CRModernMenuTracker *)tracker menuWillOpen:(NSMenu *)menu { (void)tracker; _CRMenuWillOpen(menu); }
- (void)tracker:(_CRModernMenuTracker *)tracker menuDidClose:(NSMenu *)menu { (void)tracker; _CRMenuDidClose(menu); }
- (BOOL)tracker:(_CRModernMenuTracker *)tracker openMenuAtLevel:(NSInteger)level {
    if (self.refusesWindows) return NO;
    [self add:[NSString stringWithFormat:@"open %d", (int)level]];
    if (self.room > 0) {
        [tracker menuPlacedAtLevel:level left:NO height:fmin(tracker.menus.lastObject.layout.size.height, self.room)];
    }
    if (self.whenOpening) self.whenOpening();
    return YES;
}
- (void)tracker:(_CRModernMenuTracker *)tracker closeMenuAtLevel:(NSInteger)level {
    (void)tracker;
    [self add:[NSString stringWithFormat:@"close %d", (int)level]];
}
- (void)tracker:(_CRModernMenuTracker *)tracker stateChangedAtLevel:(NSInteger)level {
    (void)tracker; (void)level;
    self.stateChanges++;
}
- (void)trackerBarStateChanged:(_CRModernMenuTracker *)tracker { (void)tracker; self.barChanges++; }
- (void)tracker:(_CRModernMenuTracker *)tracker layoutChangedAtLevel:(NSInteger)level resize:(BOOL)resize {
    (void)tracker;
    [self add:[NSString stringWithFormat:@"layout %d%@", (int)level, resize ? @" resize" : @""]];
}
- (void)tracker:(_CRModernMenuTracker *)tracker focusViewOfRow:(NSInteger)row atLevel:(NSInteger)level {
    (void)tracker;
    [self add:[NSString stringWithFormat:@"view %d.%d", (int)level, (int)row]];
}
- (void)tracker:(_CRModernMenuTracker *)tracker clearViewOfRow:(NSInteger)row atLevel:(NSInteger)level {
    (void)tracker;
    [self add:[NSString stringWithFormat:@"clear %d.%d", (int)level, (int)row]];
}
- (void)tracker:(_CRModernMenuTracker *)tracker setTimer:(NSTimeInterval)time {
    (void)tracker;
    [self add:time < 0 ? @"timer off" : [NSString stringWithFormat:@"timer %d", (int)lround(time * 1000)]];
}
- (void)tracker:(_CRModernMenuTracker *)tracker performItem:(NSMenuItem *)item row:(_CRModernMenuRow *)row {
    (void)tracker;
    [self add:[@"perform " stringByAppendingString:item ? item.title : row.title]];
    if (self.whenPerforming) self.whenPerforming();
}
- (BOOL)tracker:(_CRModernMenuTracker *)tracker performKeyEquivalent:(CRKey)key flags:(NSEventModifierFlags)flags {
    (void)tracker; (void)flags;
    [self add:key == KEY_F10 ? @"equivalent F10" : [NSString stringWithFormat:@"equivalent %C", (unichar)key]];
    return self.takesKeys;
}
- (NSMenuItem *)tracker:(_CRModernMenuTracker *)tracker itemOfKeyEquivalent:(CRKey)key flags:(NSEventModifierFlags)flags {
    (void)tracker; (void)flags;
    [self add:key & CRKeyNamed ? [NSString stringWithFormat:@"shortcut F%d", (int)(key - CRKeyF1) + 1]
                               : [NSString stringWithFormat:@"shortcut %C", (unichar)key]];
    return self.shortcutItem;
}
@end

/* What was told since the last time, without the messages to the delegates of the menus */
static const char *told(BehaviourLog *f) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in f.log) {
        if ([line hasPrefix:@"update "] || [line hasPrefix:@"will "] || [line hasPrefix:@"did "]) continue;
        [lines addObject:line];
    }
    [f.log removeAllObjects];
    return [lines componentsJoinedByString:@", "].UTF8String;
}

static const char *told_all(BehaviourLog *f) {
    NSString *all = [f.log componentsJoinedByString:@", "];
    [f.log removeAllObjects];
    return all.UTF8String;
}

#define TOLD(f, expected) ASSERT_STR_EQ(told(f), expected)

/* --- Menus --- */

static NSMenuItem *add(NSMenu *menu, NSString *title) {
    return [menu addItemWithTitle:title action:@selector(description) keyEquivalent:@""];
}

static NSMenu *menu_of(NSString *title, NSArray<NSString *> *titles, id<NSMenuDelegate> delegate) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    menu.delegate = delegate;
    for (NSString *item in titles) {
        if ([item isEqualToString:@"-"]) [menu addItem:[NSMenuItem separatorItem]];
        else add(menu, item).enabled = ![item hasPrefix:@"!"];
    }
    return menu;
}

static void set_submenu(NSMenu *menu, NSInteger index, NSMenu *submenu) {
    NSMenuItem *item = [menu itemAtIndex:index];
    item.action = NULL;
    item.submenu = submenu;
}

static NSMenu *bar_menu(NSArray<NSMenu *> *menus) {
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Bar"];
    for (NSMenu *menu in menus) {
        add(bar, menu.title);
        set_submenu(bar, bar.numberOfItems - 1, menu);
    }
    return bar;
}

/* File: 0 New, 1 Open, 2 Recent > (0 a.txt, 1 b.txt, 2 More > (0 c.txt)), 3 separator, 4 !Save (disabled), 5 Exit
   Edit: 0 Undo, 1 Redo
   View: 0 Zoom > (0 In, 1 Out), 1 Wrap, 2 Tools > (0 Spell) */
static NSArray<NSMenu *> *menus(BehaviourLog *f) {
    NSMenu *file = menu_of(@"File", @[ @"New", @"Open", @"Recent", @"-", @"!Save", @"Exit" ], f);
    NSMenu *recent = menu_of(@"Recent", @[ @"a.txt", @"b.txt", @"More" ], f);
    set_submenu(recent, 2, menu_of(@"More", @[ @"c.txt" ], f));
    set_submenu(file, 2, recent);
    NSMenu *view = menu_of(@"View", @[ @"Zoom", @"Wrap", @"Tools" ], f);
    set_submenu(view, 0, menu_of(@"Zoom", @[ @"In", @"Out" ], f));
    set_submenu(view, 2, menu_of(@"Tools", @[ @"Spell" ], f));
    return @[ file, menu_of(@"Edit", @[ @"Undo", @"Redo" ], f), view ];
}

static BehaviourLog *g_last;

/* The number of open menus is one for the whole program: a test must not leave its menus open for the next one */
static void end_last(void) {
    [g_last.tracker endSession];
    g_last = nil;
}

static BehaviourLog *fixture(void) {
    [NSApplication sharedApplication];
    end_last();
    BehaviourLog *f = g_last = [[BehaviourLog alloc] init];
    f.log = [NSMutableArray array];
    f.tracker = [[_CRModernMenuTracker alloc] initWithDelegate:f];
    return f;
}

static void set_bar(BehaviourLog *f, NSArray<NSMenu *> *menus) {
    f.tracker.barLayout = [[_CRModernMenuBarLayout alloc] initWithMenu:bar_menu(menus) width:0 askDelegate:NO];
    [f.log removeAllObjects];
}

static BehaviourLog *with_bar(void) {
    BehaviourLog *f = fixture();
    set_bar(f, menus(f));
    return f;
}

static void open_context(BehaviourLog *f, NSMenu *menu, unsigned button, BOOL keyboard) {
    [f.tracker openContextMenu:menu layout:[f layoutOf:menu] button:button byKeyboard:keyboard time:f.now / 1000];
}

/* The File menu as a context menu */
static BehaviourLog *with_context(unsigned button, BOOL keyboard) {
    BehaviourLog *f = fixture();
    open_context(f, menus(f)[0], button, keyboard);
    return f;
}

/* --- Places --- */

static _CRModernMenuPlace item_at(BehaviourLog *f, NSInteger item, double dx) {
    NSRect frame = f.tracker.barLayout.items[(NSUInteger)item].frame;
    return _CRModernMenuPlaceMake(_CRModernMenuPlaceBar, 0, NSMakePoint(NSMidX(frame) + dx, NSMidY(frame)));
}

static _CRModernMenuPlace row_at(BehaviourLog *f, NSInteger level, NSInteger row, double dx) {
    _CRModernMenuState *state = f.tracker.menus[(NSUInteger)level];
    NSRect frame = state.layout.rows[(NSUInteger)row].frame;
    return _CRModernMenuPlaceMake(_CRModernMenuPlaceMenu, level,
                                  NSMakePoint(NSMidX(frame) + dx, NSMidY(frame) - state.scrollOffset));
}

static _CRModernMenuPlace window_at(double x) {
    return _CRModernMenuPlaceMake(_CRModernMenuPlaceWindow, 0, NSMakePoint(x, 300));
}

static const _CRModernMenuPlace kOutside = { _CRModernMenuPlaceOutside, 0, { -50, -50 }, NO, { 0, 0 }, NO, { 0, 0 } };

/* --- Input --- */

static void move(BehaviourLog *f, _CRModernMenuPlace place) { [f.tracker pointerMovedTo:place time:f.now / 1000]; }
static BOOL press(BehaviourLog *f, unsigned button, _CRModernMenuPlace place) {
    return [f.tracker buttonPressed:button at:place time:f.now / 1000];
}
static BOOL release(BehaviourLog *f, unsigned button, _CRModernMenuPlace place) {
    return [f.tracker buttonReleased:button at:place time:f.now / 1000];
}
static void click(BehaviourLog *f, _CRModernMenuPlace place) {
    press(f, LEFT_BUTTON, place);
    release(f, LEFT_BUTTON, place);
}
/* The pointer comes onto a row: the first place in a menu which has just opened doesn't count */
static void hover(BehaviourLog *f, NSInteger level, NSInteger row) {
    move(f, row_at(f, level, row, -3));
    move(f, row_at(f, level, row, 0));
}
static BOOL down_with(BehaviourLog *f, CRKey key, NSEventModifierFlags flags) {
    return [f.tracker keyPressed:key flags:flags isRepeat:NO time:f.now / 1000];
}
static BOOL up(BehaviourLog *f, CRKey key) { return [f.tracker keyReleased:key flags:0 time:f.now / 1000]; }
static BOOL type(BehaviourLog *f, CRKey key) {
    BOOL used = down_with(f, key, 0);
    up(f, key);
    return used;
}
static void type_alt(BehaviourLog *f, CRKey key) {
    down_with(f, CRKeyOption, ALT);
    down_with(f, key, ALT);
    up(f, key);
    up(f, CRKeyOption);
}
static void fire(BehaviourLog *f, double ms) {
    f.now = ms;
    [f.tracker timerFiredAtTime:ms / 1000];
}

static int highlighted(BehaviourLog *f, int level) { return (int)f.tracker.menus[(NSUInteger)level].highlightedRow; }
static int focused(BehaviourLog *f, int level) { return (int)f.tracker.menus[(NSUInteger)level].focusedRow; }
static int opened(BehaviourLog *f, int level) { return (int)f.tracker.menus[(NSUInteger)level].openRow; }
static int depth(BehaviourLog *f) { return (int)f.tracker.menus.count; }

/* --- The bar and the pointer --- */

static void test_a_press_on_the_bar_opens_and_not_the_release(void) {
    BehaviourLog *f = with_bar();
    ASSERT_TRUE(press(f, LEFT_BUTTON, item_at(f, 0, 0)));
    TOLD(f, "begin, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 0);
    ASSERT_TRUE(f.tracker.active);
    ASSERT_TRUE(release(f, LEFT_BUTTON, item_at(f, 0, 0)));
    TOLD(f, "");
    ASSERT_EQ(depth(f), 1);
}

static void test_a_menu_opened_by_the_pointer_has_no_chosen_row(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    ASSERT_EQ(highlighted(f, 0), -1);
    ASSERT_EQ(focused(f, 0), -1);
    ASSERT_TRUE(f.tracker.menus[0].accessKeys == nil);
}

static void test_the_bar_changes_to_another_menu_at_once(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    told(f);
    move(f, item_at(f, 1, 0));
    TOLD(f, "close 0, open 0"); /* no timer */
    ASSERT_EQ(f.tracker.openBarItem, 1);
    ASSERT_EQ(f.tracker.highlightedBarItem, 1);
    ASSERT_EQ(focused(f, 0), -1);
}

static void test_without_an_open_menu_the_bar_only_highlights(void) {
    BehaviourLog *f = with_bar();
    ASSERT_TRUE(![f.tracker pointerMovedTo:item_at(f, 1, 0) time:0]);
    ASSERT_EQ(f.tracker.highlightedBarItem, 1);
    ASSERT_EQ(f.tracker.openBarItem, -1);
    move(f, kOutside);
    ASSERT_EQ(f.tracker.highlightedBarItem, -1);
    TOLD(f, "");
}

static void test_a_gap_between_the_items_changes_nothing(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    told(f);
    _CRModernMenuPlace gap = _CRModernMenuPlaceMake(_CRModernMenuPlaceBar, 0, NSMakePoint(1, 10));
    ASSERT_EQ([f.tracker.barLayout itemAtPoint:gap.point], -1);
    move(f, gap);
    TOLD(f, "");
    ASSERT_EQ(f.tracker.openBarItem, 0);
    ASSERT_EQ(f.tracker.highlightedBarItem, -1); /* open without the pointer on it: drawn weaker */
    move(f, item_at(f, 0, 0));
    ASSERT_EQ(f.tracker.highlightedBarItem, 0);
    TOLD(f, "");
}

static void test_a_press_on_the_open_item_closes(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    told(f);
    ASSERT_TRUE(press(f, LEFT_BUTTON, item_at(f, 0, 0)));
    TOLD(f, "close 0, end bar");
    release(f, LEFT_BUTTON, item_at(f, 0, 0));
    TOLD(f, "");
    ASSERT_EQ(f.tracker.highlightedBarItem, 0);
}

static void test_a_press_which_brings_the_pointer_to_another_item_opens_it(void) {
    BehaviourLog *f = with_bar(); /* no move in between, as with a touch screen */
    click(f, item_at(f, 0, 0));
    told(f);
    click(f, item_at(f, 2, 0));
    TOLD(f, "close 0, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 2);
}

static void test_press_drag_and_release_performs(void) {
    BehaviourLog *f = with_bar();
    press(f, LEFT_BUTTON, item_at(f, 0, 0));
    told(f);
    move(f, row_at(f, 0, 0, 0)); /* (the bar is never covered by a menu, so this is a real move) */
    ASSERT_EQ(highlighted(f, 0), 0);
    move(f, row_at(f, 0, 1, 0));
    release(f, LEFT_BUTTON, row_at(f, 0, 1, 0));
    TOLD(f, "close 0, end performed, perform Open");
}

static void test_drag_along_the_bar_and_release_leaves_the_last_menu_open(void) {
    BehaviourLog *f = with_bar();
    press(f, LEFT_BUTTON, item_at(f, 0, 0));
    move(f, item_at(f, 1, 0));
    told(f);
    release(f, LEFT_BUTTON, item_at(f, 1, 0));
    TOLD(f, "");
    ASSERT_EQ(f.tracker.openBarItem, 1);
    click(f, row_at(f, 0, 0, 0));
    TOLD(f, "close 0, end performed, perform Undo");
}

/* Beside the menu, never over it; but a click with a small movement leaves the menu open */
static void test_drag_from_the_bar_and_release_elsewhere_closes_the_menu(void) {
    for (int far = 0; far < 2; far++) {
        BehaviourLog *f = with_bar();
        _CRModernMenuPlace title = item_at(f, 0, 0), beside = window_at(300);
        title.hasScreenPoint = beside.hasScreenPoint = YES;
        title.screenPoint = NSMakePoint(500, 500);
        beside.screenPoint = NSMakePoint(500, far ? 521 : 519);
        press(f, LEFT_BUTTON, title);
        move(f, beside);
        told(f);
        ASSERT_TRUE(release(f, LEFT_BUTTON, beside));
        TOLD(f, far ? "close 0, end press" : "");
        ASSERT_EQ(depth(f), far ? 0 : 1);
    }
}

/* Where nobody knows the points on the screen (Wayland) the ones in the window tell how far it is */
static void test_drag_from_the_bar_is_measured_in_the_window(void) {
    for (int far = 0; far < 2; far++) {
        for (int outside = 0; outside < 2; outside++) {
            BehaviourLog *f = with_bar();
            _CRModernMenuPlace title = item_at(f, 0, 0), beside = window_at(300);
            if (outside) beside.kind = _CRModernMenuPlaceOutside;
            title.hasWindowPoint = beside.hasWindowPoint = YES;
            title.windowPoint = NSMakePoint(30, 210);
            beside.windowPoint = NSMakePoint(30, far ? 231 : 229);
            press(f, LEFT_BUTTON, title);
            move(f, beside);
            told(f);
            ASSERT_TRUE(release(f, LEFT_BUTTON, beside));
            TOLD(f, far ? "close 0, end press" : "");
        }
    }
}

static void test_an_item_without_a_menu_is_performed_by_a_click(void) {
    BehaviourLog *f = fixture();
    NSMenu *bar = bar_menu(menus(f));
    add(bar, @"Help");
    f.tracker.barLayout = [[_CRModernMenuBarLayout alloc] initWithMenu:bar width:0 askDelegate:NO];
    press(f, LEFT_BUTTON, item_at(f, 3, 0));
    TOLD(f, "");
    ASSERT_TRUE(f.tracker.barPressed);
    release(f, LEFT_BUTTON, item_at(f, 3, 0));
    TOLD(f, "perform Help");
    /* not when the button is released elsewhere */
    press(f, LEFT_BUTTON, item_at(f, 3, 0));
    move(f, window_at(0));
    ASSERT_TRUE(!f.tracker.barPressed);
    release(f, LEFT_BUTTON, window_at(0));
    TOLD(f, "");
    /* with a menu open: the pointer on it leaves that open, a click closes and performs */
    click(f, item_at(f, 0, 0));
    move(f, item_at(f, 3, 0));
    TOLD(f, "begin, open 0");
    click(f, item_at(f, 3, 0));
    TOLD(f, "close 0, end performed, perform Help");
}

/* --- Rows and the pointer --- */

static void test_a_click_on_a_row_performs_it_on_the_release(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    hover(f, 0, 0);
    told(f);
    press(f, LEFT_BUTTON, row_at(f, 0, 0, 0));
    TOLD(f, "");
    ASSERT_TRUE(f.tracker.menus[0].pressed);
    release(f, LEFT_BUTTON, row_at(f, 0, 0, 0));
    TOLD(f, "close 0, end performed, perform New");
    ASSERT_TRUE(!f.tracker.active);
}

/* As in the menus of macOS and Windows: it does not matter where in the menus the button went down */
static void test_a_release_performs_the_row_under_the_pointer(void) {
    for (int context = 0; context < 2; context++) {
        for (int from = 0; from < 5; from += 2) { /* a row, one with a submenu, a disabled one */
            BehaviourLog *f = context ? with_context(0, NO) : with_bar();
            if (!context) click(f, item_at(f, 0, 0));
            press(f, LEFT_BUTTON, row_at(f, 0, from, 0));
            move(f, row_at(f, 0, 1, 0));
            ASSERT_TRUE(!f.tracker.menus[0].pressed);
            told(f);
            release(f, LEFT_BUTTON, row_at(f, 0, 1, 0));
            TOLD(f, "close 0, end performed, perform Open");
        }
    }
    /* away and back */
    BehaviourLog *f = with_context(0, NO);
    press(f, LEFT_BUTTON, row_at(f, 0, 0, 0));
    move(f, window_at(300));
    move(f, row_at(f, 0, 0, 0));
    told(f);
    release(f, LEFT_BUTTON, row_at(f, 0, 0, 0));
    TOLD(f, "close 0, end performed, perform New");
}

static void test_a_drag_into_a_submenu_performs_there(void) {
    BehaviourLog *f = with_context(0, NO);
    hover(f, 0, 2);
    press(f, LEFT_BUTTON, row_at(f, 0, 2, 0));
    fire(f, 400);
    ASSERT_EQ(depth(f), 2);
    move(f, row_at(f, 1, 0, 0));
    move(f, row_at(f, 1, 0, 3));
    told(f);
    release(f, LEFT_BUTTON, row_at(f, 1, 0, 3));
    TOLD(f, "close 1, close 0, end performed, perform a.txt");
}

/* A disabled row and a separator; on a row with a submenu that opens */
static void test_a_release_after_a_drag_which_performs_nothing(void) {
    unsigned buttons[] = { LEFT_BUTTON, RIGHT_BUTTON };
    for (int b = 0; b < 2; b++) {
        BehaviourLog *f = with_context(0, NO);
        for (int row = 3; row <= 4; row++) {
            press(f, buttons[b], row_at(f, 0, 0, 0));
            move(f, row_at(f, 0, row, 0));
            told(f);
            release(f, buttons[b], row_at(f, 0, row, 0));
            TOLD(f, "");
            ASSERT_EQ(depth(f), 1);
            /* the button is up: another release without a press does nothing */
            move(f, row_at(f, 0, 1, 0));
            release(f, buttons[b], row_at(f, 0, 1, 0));
            TOLD(f, "");
        }
        press(f, buttons[b], row_at(f, 0, 0, 0));
        move(f, row_at(f, 0, 2, 0));
        told(f);
        release(f, buttons[b], row_at(f, 0, 2, 0));
        TOLD(f, "open 1, timer off");
    }
}

/* Outside is where no menu and no item of the bar is */
static void test_a_press_in_a_menu_released_outside_closes_all_menus(void) {
    unsigned buttons[] = { LEFT_BUTTON, RIGHT_BUTTON };
    for (int b = 0; b < 2; b++) {
        for (int where = 0; where < 5; where++) {
            for (int from = 0; from < 5; from += 2) { /* a row, one with a submenu, a disabled one */
                BehaviourLog *f = where < 3 ? with_context(0, NO) : with_bar();
                if (where >= 3) click(f, item_at(f, 0, 0));
                NSSize size = f.tracker.menus[0].layout.size;
                _CRModernMenuPlace shadow = _CRModernMenuPlaceMake(_CRModernMenuPlaceMenu, 0, NSMakePoint(20, size.height + 4));
                NSRect last = f.tracker.barLayout.items.lastObject.frame;
                _CRModernMenuPlace bar = _CRModernMenuPlaceMake(_CRModernMenuPlaceBar, 0, NSMakePoint(NSMaxX(last) + 100, NSMidY(last)));
                _CRModernMenuPlace places[] = { window_at(300), kOutside, shadow, window_at(300), bar };
                press(f, buttons[b], row_at(f, 0, from, 0));
                move(f, places[where]);
                told(f);
                ASSERT_TRUE(release(f, buttons[b], places[where]));
                TOLD(f, "close 0, end press");
                ASSERT_TRUE(!release(f, buttons[b], places[where]));
                TOLD(f, "");
            }
        }
    }
    /* on an item of the bar, whose menu has opened, it stays */
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    press(f, LEFT_BUTTON, row_at(f, 0, 0, 0));
    move(f, item_at(f, 1, 0));
    told(f);
    release(f, LEFT_BUTTON, item_at(f, 1, 0));
    TOLD(f, "");
    ASSERT_EQ(depth(f), 1);
    /* a release without a press closes nothing */
    move(f, window_at(300));
    release(f, LEFT_BUTTON, window_at(300));
    TOLD(f, "");
}

/* The press which opened the menu, too, but not where it went down */
static void test_the_press_which_opened_a_menu_released_outside(void) {
    _CRModernMenuPlace near = window_at(100), slipped = window_at(110), far = window_at(200);
    near.hasScreenPoint = slipped.hasScreenPoint = far.hasScreenPoint = YES;
    near.screenPoint = NSMakePoint(500, 500);
    slipped.screenPoint = NSMakePoint(510, 500);
    far.screenPoint = NSMakePoint(600, 500);
    BehaviourLog *f = with_context(RIGHT_BUTTON, NO);
    told(f);
    move(f, near);
    move(f, row_at(f, 0, 0, 0)); /* (which is at the pointer) */
    move(f, slipped);
    told(f);
    release(f, RIGHT_BUTTON, slipped);
    TOLD(f, "");
    ASSERT_EQ(depth(f), 1);
    f = with_context(RIGHT_BUTTON, NO);
    move(f, near);
    move(f, row_at(f, 0, 0, 0));
    move(f, far);
    told(f);
    release(f, RIGHT_BUTTON, far);
    TOLD(f, "close 0, end press");
    /* past the menu */
    f = with_context(RIGHT_BUTTON, NO);
    told(f);
    move(f, near);
    move(f, slipped);
    move(f, far);
    release(f, RIGHT_BUTTON, far);
    TOLD(f, "close 0, end press");
    /* from the bar */
    f = with_bar();
    press(f, LEFT_BUTTON, item_at(f, 0, 0));
    move(f, row_at(f, 0, 0, 0));
    move(f, window_at(300));
    told(f);
    release(f, LEFT_BUTTON, window_at(300));
    TOLD(f, "close 0, end press");
}

static void test_disabled_rows_and_separators_do_nothing(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    hover(f, 0, 1);
    told(f);
    for (int row = 3; row <= 4; row++) {
        move(f, row_at(f, 0, row, 0));
        ASSERT_EQ(highlighted(f, 0), -1);
        click(f, row_at(f, 0, row, 0));
        ASSERT_EQ(highlighted(f, 0), -1);
        TOLD(f, "");
        ASSERT_EQ(depth(f), 1);
    }
}

static void test_a_left_press_outside_only_closes(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    told(f);
    ASSERT_TRUE(press(f, LEFT_BUTTON, window_at(300)));
    TOLD(f, "close 0, end press");
    ASSERT_TRUE(!release(f, LEFT_BUTTON, window_at(300)));
    TOLD(f, "");
}

static void test_a_right_press_outside_closes_and_is_passed_on(void) {
    BehaviourLog *f = with_context(0, NO);
    told(f);
    press(f, RIGHT_BUTTON, window_at(300));
    TOLD(f, "close 0, end press pass");
    /* outside of the window nobody can get it */
    f = with_context(0, NO);
    told(f);
    press(f, RIGHT_BUTTON, kOutside);
    TOLD(f, "close 0, end press");
}

static void test_the_right_button_is_as_the_left_one_in_the_menus(void) {
    for (int bar = 0; bar < 2; bar++) {
        BehaviourLog *f = bar ? with_bar() : with_context(0, NO);
        if (bar) click(f, item_at(f, 0, 0));
        told(f);
        press(f, RIGHT_BUTTON, row_at(f, 0, 2, 0));
        release(f, RIGHT_BUTTON, row_at(f, 0, 2, 0));
        TOLD(f, "timer 400, open 1, timer off");
        press(f, RIGHT_BUTTON, row_at(f, 0, 0, 0));
        ASSERT_TRUE(f.tracker.menus[0].pressed);
        told(f);
        move(f, row_at(f, 0, 1, 0));
        release(f, RIGHT_BUTTON, row_at(f, 0, 1, 0));
        TOLD(f, "close 1, close 0, timer off, end performed, perform Open");
    }
    /* another one performs nothing */
    BehaviourLog *f = with_context(0, NO);
    hover(f, 0, 0);
    told(f);
    press(f, CRButtonMiddle, row_at(f, 0, 0, 0));
    ASSERT_TRUE(!f.tracker.menus[0].pressed);
    release(f, CRButtonMiddle, row_at(f, 0, 0, 0));
    TOLD(f, "");
}

/* --- Context menus --- */

static void test_the_release_right_after_a_context_menu_opened_does_nothing(void) {
    BehaviourLog *f = with_context(RIGHT_BUTTON, NO);
    TOLD(f, "begin, open 0");
    /* the menu had to move under the pointer: a row is there; the hand shakes a little */
    ASSERT_TRUE(release(f, RIGHT_BUTTON, row_at(f, 0, 1, 0)));
    TOLD(f, "");
    f = with_context(RIGHT_BUTTON, NO);
    told(f);
    move(f, row_at(f, 0, 1, 0));
    move(f, row_at(f, 0, 1, 3));
    release(f, RIGHT_BUTTON, row_at(f, 0, 1, 3));
    TOLD(f, "");
    ASSERT_EQ(depth(f), 1);
}

static void test_a_release_after_a_drag_in_a_context_menu_performs(void) {
    BehaviourLog *f = with_context(RIGHT_BUTTON, NO);
    told(f);
    move(f, row_at(f, 0, 0, 0));
    move(f, row_at(f, 0, 1, 0));
    release(f, RIGHT_BUTTON, row_at(f, 0, 1, 0));
    TOLD(f, "close 0, end performed, perform Open");
    /* on a row with a submenu it opens that */
    f = with_context(RIGHT_BUTTON, NO);
    told(f);
    move(f, row_at(f, 0, 0, 0));
    move(f, row_at(f, 0, 2, 0));
    release(f, RIGHT_BUTTON, row_at(f, 0, 2, 0));
    TOLD(f, "timer 400, open 1, timer off");
}

static void test_a_context_menu_opened_by_the_keyboard_has_its_first_row_chosen(void) {
    BehaviourLog *f = with_context(0, YES);
    ASSERT_EQ(focused(f, 0), 0);
    f = with_context(RIGHT_BUTTON, NO);
    ASSERT_EQ(focused(f, 0), -1);
    ASSERT_EQ(highlighted(f, 0), -1);
}

static void test_left_and_right_do_nothing_without_a_bar(void) {
    BehaviourLog *f = with_context(0, YES);
    told(f);
    ASSERT_TRUE(type(f, CRKeyRight));
    ASSERT_TRUE(type(f, CRKeyLeft));
    TOLD(f, "");
    ASSERT_EQ(focused(f, 0), 0);
}

static void test_escape_in_a_context_menu_ends_it(void) {
    BehaviourLog *f = with_context(0, YES);
    told(f);
    type(f, CRKeyEscape);
    TOLD(f, "close 0, end escape");
}

static void test_a_context_menu_ends_the_session_before(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    told(f);
    NSMenu *context = menu_of(@"Context", @[ @"Cut" ], f);
    open_context(f, context, 0, NO);
    TOLD(f, "close 0, end outside, begin, open 0");
    /* the bar is only a part of the window now */
    press(f, RIGHT_BUTTON, item_at(f, 1, 0));
    TOLD(f, "close 0, end press pass");
}

/* --- Submenus and the pointer --- */

static void test_a_submenu_opens_when_the_pointer_rests_for_the_delay(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    told(f);
    f.now = 1000;
    move(f, row_at(f, 0, 2, 0));
    TOLD(f, "timer 1400");
    f.now = 1200;
    move(f, row_at(f, 0, 2, 5)); /* within the row: the time goes on */
    TOLD(f, "");
    fire(f, 1399);
    TOLD(f, "timer 1400"); /* too early */
    fire(f, 1400);
    TOLD(f, "open 1");
    ASSERT_EQ(opened(f, 0), 2);
    ASSERT_EQ(highlighted(f, 0), 2);
    ASSERT_EQ(focused(f, 1), -1);
}

static void test_the_delay_is_the_one_of_the_system(void) {
    BehaviourLog *f = with_bar();
    ASSERT_DOUBLE_EQ(f.tracker.submenuDelay, 0.4, 0);
    f.tracker.submenuDelay = 0.1;
    click(f, item_at(f, 0, 0));
    told(f);
    move(f, row_at(f, 0, 2, 0));
    TOLD(f, "timer 100");
}

static void test_leaving_the_row_before_the_delay_opens_nothing(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    move(f, row_at(f, 0, 2, 0));
    told(f);
    move(f, row_at(f, 0, 1, 0));
    TOLD(f, "timer off");
    move(f, row_at(f, 0, 2, 0));
    move(f, row_at(f, 0, 3, 0)); /* a separator */
    TOLD(f, "timer 400, timer off");
    move(f, row_at(f, 0, 2, 0));
    move(f, kOutside);
    TOLD(f, "timer 400, timer off");
}

static void test_a_click_on_the_row_opens_its_submenu_at_once(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    move(f, row_at(f, 0, 2, 0));
    told(f);
    press(f, LEFT_BUTTON, row_at(f, 0, 2, 0));
    TOLD(f, "");
    release(f, LEFT_BUTTON, row_at(f, 0, 2, 0));
    TOLD(f, "open 1, timer off");
    click(f, row_at(f, 0, 2, 0)); /* again: it stays */
    TOLD(f, "");
    ASSERT_EQ(depth(f), 2);
}

/* File > Recent is open, by the pointer, at 400 ms; the pointer is on the row "Recent" */
static BehaviourLog *with_submenu(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    move(f, row_at(f, 0, 2, 0));
    fire(f, 400);
    told(f);
    return f;
}

static void test_a_submenu_closes_the_delay_after_the_pointer_went_to_another_row(void) {
    BehaviourLog *f = with_submenu();
    f.now = 1000;
    hover(f, 0, 1);
    TOLD(f, "timer 1400");
    ASSERT_EQ(highlighted(f, 0), 1);
    ASSERT_EQ(opened(f, 0), 2);
    fire(f, 1400);
    TOLD(f, "close 1");
    ASSERT_EQ(opened(f, 0), -1);
    ASSERT_EQ(highlighted(f, 0), 1);
}

static void test_each_row_on_the_way_begins_the_delay_anew(void) {
    BehaviourLog *f = with_submenu();
    f.now = 1000;
    hover(f, 0, 1);
    f.now = 1300;
    move(f, row_at(f, 0, 0, 0));
    TOLD(f, "timer 1400, timer 1700");
}

static void test_the_way_back_within_the_delay_keeps_the_submenu(void) {
    BehaviourLog *f = with_submenu();
    hover(f, 0, 1);
    TOLD(f, "timer 800");
    move(f, row_at(f, 0, 2, 0)); /* onto its row */
    TOLD(f, "timer off");
    move(f, row_at(f, 0, 1, 0));
    move(f, row_at(f, 1, 0, 0)); /* into the submenu */
    TOLD(f, "timer 800, timer off");
    ASSERT_EQ(depth(f), 2);
}

static void test_the_row_stays_highlighted_while_the_pointer_is_in_its_submenu(void) {
    BehaviourLog *f = with_submenu();
    hover(f, 1, 0);
    ASSERT_EQ(opened(f, 0), 2);
    ASSERT_EQ(highlighted(f, 0), -1); /* the view draws the open row as if the pointer were on it */
    ASSERT_EQ(highlighted(f, 1), 0);
    TOLD(f, "");
}

static void test_from_one_submenu_to_another(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 2, 0));
    move(f, row_at(f, 0, 0, 0));
    fire(f, 400);
    told(f);
    f.now = 1000;
    hover(f, 0, 2);
    TOLD(f, "timer 1400");
    fire(f, 1400);
    TOLD(f, "close 1, open 1");
    ASSERT_EQ(opened(f, 0), 2);
}

static void test_the_pointer_in_an_inner_menu_keeps_all_menus_before_it(void) {
    BehaviourLog *f = with_submenu();
    hover(f, 1, 2);
    fire(f, 800);
    TOLD(f, "timer 800, open 2");
    hover(f, 0, 1);
    TOLD(f, "timer 1200");
    move(f, row_at(f, 2, 0, 0));
    TOLD(f, "timer off");
    ASSERT_EQ(depth(f), 3);
    /* and all of them close when the time is over */
    move(f, row_at(f, 0, 1, 0));
    told(f);
    fire(f, 1200);
    TOLD(f, "close 2, close 1");
}

static void test_leaving_the_menus(void) {
    /* from the first menu the submenu closes after the delay, from the submenu it stays */
    BehaviourLog *f = with_submenu();
    hover(f, 0, 2);
    move(f, kOutside);
    TOLD(f, "timer 800");
    fire(f, 800);
    TOLD(f, "close 1");
    f = with_submenu();
    hover(f, 1, 0);
    move(f, kOutside);
    TOLD(f, "");
    ASSERT_EQ(highlighted(f, 1), -1);
    ASSERT_EQ(depth(f), 2);
}

static void test_from_the_row_to_a_separator_the_submenu_closes_after_the_delay(void) {
    BehaviourLog *f = with_submenu();
    move(f, row_at(f, 0, 2, 3));
    move(f, row_at(f, 0, 3, 0));
    TOLD(f, "timer 800");
}

static void test_a_row_of_a_submenu_is_performed_with_all_menus_closed(void) {
    BehaviourLog *f = with_submenu();
    hover(f, 1, 1);
    click(f, row_at(f, 1, 1, 0));
    TOLD(f, "close 1, close 0, end performed, perform b.txt");
}

static void test_a_search_result_may_open_a_submenu(void) {
    BehaviourLog *f = fixture();
    NSMenu *context = menu_of(@"Context", @[ @"Lists" ], f);
    set_submenu(context, 0, menu_of(@"Lists", @[ @"One" ], f));
    _CRModernMenuRow *row = [_CRModernMenuRow rowWithTitle:@"Lists" path:@"Context" shortcut:nil enabled:YES];
    row.item = [context itemAtIndex:0];
    [f.tracker openContextMenu:nil layout:[[_CRModernMenuLayout alloc] initWithRows:@[ row ] options:kOptions]
                        button:0 byKeyboard:NO time:0];
    told(f);
    hover(f, 0, 0);
    TOLD(f, "timer 400");
    click(f, row_at(f, 0, 0, 0));
    TOLD(f, "open 1, timer off");
    type(f, CRKeyRight);
    ASSERT_EQ(focused(f, 1), 0);
    type(f, CRKeyLeft);
    TOLD(f, "close 1");
    ASSERT_EQ(focused(f, 0), 0);
}

/* --- A pointer which lies still --- */

static void test_a_pointer_which_lies_still_does_not_take_the_highlight_back(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    hover(f, 0, 0);
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), 1);
    ASSERT_EQ(highlighted(f, 0), -1);
    move(f, row_at(f, 0, 0, 0));
    ASSERT_EQ(focused(f, 0), 1);
    ASSERT_EQ(highlighted(f, 0), -1);
    /* one point is enough */
    move(f, row_at(f, 0, 0, 1));
    ASSERT_EQ(focused(f, 0), -1);
    ASSERT_EQ(highlighted(f, 0), 0);
}

static void test_a_menu_which_opens_under_the_pointer_highlights_nothing(void) {
    BehaviourLog *f = with_bar();
    move(f, window_at(20));
    type_alt(f, 'f');
    move(f, row_at(f, 0, 1, 0)); /* the menu is there now */
    ASSERT_EQ(focused(f, 0), 0);
    ASSERT_EQ(highlighted(f, 0), -1);
    /* with places on the screen it is certain, also for a real move */
    f = with_bar();
    type_alt(f, 'f');
    _CRModernMenuPlace place = window_at(20);
    place.hasScreenPoint = YES;
    place.screenPoint = NSMakePoint(500, 400);
    move(f, place);
    type(f, CRKeyRight);
    _CRModernMenuPlace inside = row_at(f, 0, 1, 0);
    inside.hasScreenPoint = YES;
    inside.screenPoint = place.screenPoint;
    move(f, inside);
    ASSERT_EQ(highlighted(f, 0), -1);
    type(f, CRKeyRight);
    inside.screenPoint.x++;
    move(f, inside);
    ASSERT_EQ(highlighted(f, 0), 1);
}

static void test_the_first_move_away_from_a_row_counts_after_its_submenu_opened(void) {
    BehaviourLog *f = with_submenu();
    move(f, item_at(f, 1, 0));
    TOLD(f, "close 1, close 0, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 1);
    f = with_submenu();
    move(f, window_at(300));
    TOLD(f, "timer 800");
    ASSERT_EQ(highlighted(f, 0), -1);
}

static void test_a_menu_which_scrolls_under_the_pointer_keeps_the_highlight(void) {
    BehaviourLog *f = fixture();
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (int i = 0; i < 40; i++) [titles addObject:[NSString stringWithFormat:@"Row %d", i]];
    f.room = 200;
    open_context(f, menu_of(@"Long", titles, f), 0, NO);
    hover(f, 0, 0);
    _CRModernMenuPlace place = row_at(f, 0, 0, 0);
    type(f, CRKeyUp);
    ASSERT_EQ(focused(f, 0), 39);
    ASSERT_TRUE(f.tracker.menus[0].scrollOffset > 0);
    move(f, place);
    ASSERT_EQ(focused(f, 0), 39);
    ASSERT_EQ(highlighted(f, 0), -1);
}

/* --- Keys in a menu --- */

static void test_down_and_up_go_around_and_skip_what_cannot_be_chosen(void) {
    BehaviourLog *f = with_context(0, YES);
    int down[] = { 1, 2, 5, 0 }, back[] = { 5, 2, 1, 0 };
    for (int i = 0; i < 4; i++) {
        ASSERT_TRUE(type(f, CRKeyDown));
        ASSERT_EQ(focused(f, 0), down[i]);
    }
    for (int i = 0; i < 4; i++) {
        type(f, CRKeyUp);
        ASSERT_EQ(focused(f, 0), back[i]);
    }
    /* a menu opened by the pointer: the first one, or the last one */
    f = with_context(0, NO);
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), 0);
    f = with_context(0, NO);
    type(f, CRKeyUp);
    ASSERT_EQ(focused(f, 0), 5);
}

static void test_the_keyboard_goes_on_from_the_row_with_the_pointer(void) {
    BehaviourLog *f = with_context(0, NO);
    hover(f, 0, 1);
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), 2);
}

static void test_enter_and_space_perform_on_the_release(void) {
    CRKey keys[] = { CRKeyReturn, CRKeyKeypadEnter, ' ' };
    for (int i = 0; i < 3; i++) {
        BehaviourLog *f = with_context(0, YES);
        told(f);
        ASSERT_TRUE(down_with(f, keys[i], 0));
        TOLD(f, "");
        ASSERT_TRUE(up(f, keys[i]));
        TOLD(f, "close 0, end performed, perform New");
    }
}

static void test_a_held_enter_which_opened_a_menu_performs_nothing(void) {
    BehaviourLog *f = with_bar();
    type(f, KEY_F10);
    down_with(f, CRKeyReturn, 0);
    told(f);
    [f.tracker keyPressed:CRKeyReturn flags:0 isRepeat:YES time:0.5];
    up(f, CRKeyReturn);
    TOLD(f, "");
    ASSERT_EQ(depth(f), 1);
}

static void test_another_key_takes_enter_back(void) {
    BehaviourLog *f = with_context(0, YES);
    down_with(f, CRKeyReturn, 0);
    down_with(f, CRKeyDown, 0);
    told(f);
    up(f, CRKeyReturn);
    TOLD(f, "");
}

/* The present choice of a pop-up button: the first row to be highlighted */
static void test_a_row_can_be_chosen_when_the_menu_opens(void) {
    BehaviourLog *f = with_context(0, NO);
    [f.tracker chooseRow:1 byKeyboard:NO];
    ASSERT_EQ(highlighted(f, 0), 1);
    ASSERT_EQ(focused(f, 0), -1);
    /* the pointer, which has not been in the menu, doesn't take it away before it comes to a row */
    move(f, window_at(500));
    ASSERT_EQ(highlighted(f, 0), 1);
    move(f, row_at(f, 0, 5, 0));
    ASSERT_EQ(highlighted(f, 0), 5);
    move(f, window_at(500));
    ASSERT_EQ(highlighted(f, 0), -1);
    /* with the keyboard */
    f = with_context(0, YES);
    [f.tracker chooseRow:5 byKeyboard:YES];
    ASSERT_EQ(focused(f, 0), 5);
    ASSERT_EQ(highlighted(f, 0), -1);
    /* not one which can't be chosen */
    [f.tracker chooseRow:4 byKeyboard:YES];
    [f.tracker chooseRow:99 byKeyboard:YES];
    ASSERT_EQ(focused(f, 0), 5);
}

static void test_right_opens_a_submenu_at_once_with_its_first_row(void) {
    CRKey keys[] = { CRKeyRight, CRKeyReturn, ' ' };
    for (int i = 0; i < 3; i++) {
        BehaviourLog *f = with_context(0, YES);
        type(f, CRKeyDown);
        type(f, CRKeyDown);
        told(f);
        type(f, keys[i]);
        TOLD(f, "open 1");
        ASSERT_EQ(opened(f, 0), 2);
        ASSERT_EQ(focused(f, 0), -1);
        ASSERT_EQ(focused(f, 1), 0);
    }
}

static void test_left_and_escape_close_a_submenu_and_go_to_its_row(void) {
    CRKey keys[] = { CRKeyLeft, CRKeyEscape };
    for (int i = 0; i < 2; i++) {
        BehaviourLog *f = with_context(0, YES);
        type(f, CRKeyDown);
        type(f, CRKeyDown);
        type(f, CRKeyRight);
        told(f);
        type(f, keys[i]);
        TOLD(f, "close 1");
        ASSERT_EQ(focused(f, 0), 2);
        ASSERT_EQ(opened(f, 0), -1);
    }
}

static void test_the_keys_are_the_same_when_a_submenu_opened_to_the_left(void) {
    BehaviourLog *f = with_context(0, YES);
    type(f, CRKeyDown);
    type(f, CRKeyDown);
    type(f, CRKeyRight);
    [f.tracker menuPlacedAtLevel:1 left:YES height:f.tracker.menus[1].layout.size.height];
    ASSERT_TRUE(f.tracker.menus[1].opensLeft);
    told(f);
    type(f, CRKeyLeft);
    TOLD(f, "close 1");
    type(f, CRKeyRight);
    TOLD(f, "open 1");
}

static void test_right_in_a_submenu_opened_by_the_pointer_chooses_its_first_row(void) {
    BehaviourLog *f = with_submenu();
    type(f, CRKeyRight);
    TOLD(f, "");
    ASSERT_EQ(focused(f, 1), 0);
}

static void test_a_key_stops_the_timers(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    move(f, row_at(f, 0, 2, 0));
    told(f);
    type(f, CRKeyDown);
    TOLD(f, "timer off");
    /* what is about to close does so at once */
    f = with_submenu();
    hover(f, 0, 1);
    told(f);
    type(f, CRKeyDown);
    TOLD(f, "close 1, timer off");
    ASSERT_EQ(focused(f, 0), 2);
}

static void test_unknown_keys_and_tab_without_a_bar_are_used_up(void) {
    BehaviourLog *f = with_context(0, YES);
    told(f);
    ASSERT_TRUE(type(f, CRKeyTab));
    ASSERT_TRUE(type(f, 'x'));
    ASSERT_TRUE(type(f, CRKeyInsert));
    ASSERT_TRUE(type(f, CRKeyF1));
    ASSERT_TRUE(!down_with(f, CRKeyF1 + 3, ALT)); /* Alt+F4 and Alt+Space are the system's */
    ASSERT_TRUE(!down_with(f, ' ', ALT));
    ASSERT_EQ(depth(f), 1);
    ASSERT_EQ(focused(f, 0), 0);
}

static void test_home_end_and_the_page_keys_go_to_the_first_and_last_row(void) {
    /* the first and the last row can't be chosen */
    BehaviourLog *f = fixture();
    open_context(f, menu_of(@"Ends", @[ @"!Off", @"One", @"Two", @"Three", @"-", @"!Off too" ], f), 0, NO);
    CRKey keys[] = { CRKeyEnd, CRKeyHome, CRKeyPageDown, CRKeyPageUp };
    int rows[] = { 3, 1, 3, 1 };
    for (int i = 0; i < 4; i++) {
        ASSERT_TRUE(type(f, keys[i]));
        ASSERT_EQ(focused(f, 0), rows[i]);
        type(f, keys[i]); /* and it stays there */
        ASSERT_EQ(focused(f, 0), rows[i]);
    }
}

/* 40 rows of 26 points, of which 6 show */
static BehaviourLog *with_long(BOOL list) {
    BehaviourLog *f = fixture();
    f.tracker.isList = list;
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (int i = 0; i < 40; i++) [titles addObject:[NSString stringWithFormat:@"Row %d", i]];
    NSMenu *menu = menu_of(@"Long", titles, f);
    set_submenu(menu, 1, menu_of(@"Sub", @[ @"One" ], f));
    f.room = 162; /* 156 of rows */
    open_context(f, menu, 0, YES);
    return f;
}

static BehaviourLog *with_long_menu(void) { return with_long(NO); }

static void test_a_menu_without_room_scrolls(void) {
    BehaviourLog *f = with_long_menu();
    TOLD(f, "begin, open 0, layout 0");
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].layout.size.height, 162, 0);
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, 0, 0);
    ASSERT_EQ(focused(f, 0), 0);
    /* a row which isn't visible scrolls into sight */
    for (int i = 0; i < 6; i++) type(f, CRKeyDown);
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, 26, 0);
    type(f, CRKeyUp);
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, 26, 0);
    /* with more room it shows more */
    [f.tracker menuPlacedAtLevel:0 left:NO height:390];
    TOLD(f, "layout 0");
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].layout.size.height, 390, 0);
    ASSERT_EQ(focused(f, 0), 5);
    [f.tracker menuPlacedAtLevel:0 left:NO height:390];
    TOLD(f, "");
}

static void test_home_end_and_the_page_keys_scroll_a_long_menu_to_the_row(void) {
    BehaviourLog *f = with_long_menu();
    CRKey keys[] = { CRKeyEnd, CRKeyHome, CRKeyPageDown, CRKeyPageUp };
    for (int i = 0; i < 4; i++) {
        type(f, keys[i]);
        ASSERT_EQ(focused(f, 0), i % 2 ? 0 : 39);
        ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, i % 2 ? 0 : 40 * 26 - 156, 0);
    }
    /* a submenu which the pointer has opened closes: its row is not the chosen one any more */
    hover(f, 0, 1);
    fire(f, 400);
    ASSERT_EQ(depth(f), 2);
    hover(f, 0, 0);
    type(f, CRKeyEnd);
    ASSERT_EQ(depth(f), 1);
    ASSERT_EQ(focused(f, 0), 39);
}

/* --- Letters without Alt --- */

/* 0 Back, 1 !Best (disabled), 2 Bench, 3 Bear, 4 Éclair, 5 Straße > (0 One) */
static BehaviourLog *with_words(void) {
    BehaviourLog *f = fixture();
    NSMenu *menu = menu_of(@"Words", @[ @"Back", @"!Best", @"Bench", @"Bear", @"\u00c9clair", @"Stra\u00dfe" ], f);
    /* the exclamation mark is only the sign for disabled */
    [menu itemAtIndex:1].title = @"Best";
    set_submenu(menu, 5, menu_of(@"Sub", @[ @"One" ], f));
    open_context(f, menu, 0, NO);
    told(f);
    return f;
}

static void test_a_letter_chooses_the_first_row_which_begins_with_it(void) {
    BehaviourLog *f = with_words();
    ASSERT_TRUE(type(f, 'b'));
    ASSERT_EQ(focused(f, 0), 0);
    f.now = 5000;
    type(f, 's'); /* a row with a submenu: chosen, not opened */
    ASSERT_EQ(focused(f, 0), 5);
    TOLD(f, "");
    ASSERT_EQ(depth(f), 1);
}

static void test_quick_letters_add_up_and_begin_anew_after_a_pause(void) {
    BehaviourLog *f = with_words();
    type(f, 'b');
    f.now = 900;
    type(f, 'e'); /* "be"; Best is disabled */
    ASSERT_EQ(focused(f, 0), 2);
    f.now = 1800; /* the pause counts from the last letter */
    type(f, 'a');
    ASSERT_EQ(focused(f, 0), 3);
    f.now = 2900;
    type(f, 'b');
    ASSERT_EQ(focused(f, 0), 0);
    /* another key ends the word too */
    type(f, CRKeyEnd);
    type(f, 'b');
    ASSERT_EQ(focused(f, 0), 0);
}

static void test_letters_which_no_row_begins_with_change_nothing(void) {
    BehaviourLog *f = with_words();
    ASSERT_TRUE(type(f, 'x'));
    ASSERT_EQ(focused(f, 0), -1);
    f.now = 5000;
    hover(f, 0, 3);
    type(f, 'e');
    type(f, 'x'); /* (Éclair stays) */
    ASSERT_EQ(focused(f, 0), 4);
    f.now = 10000;
    type(f, 'l'); /* in the middle of a title */
    ASSERT_EQ(focused(f, 0), 4);
    TOLD(f, "");
}

static void test_case_and_accents_do_not_count_for_the_letters(void) {
    BehaviourLog *f = with_words();
    [f.tracker keyPressed:'E' flags:NSEventModifierFlagShift isRepeat:NO time:0];
    ASSERT_EQ(focused(f, 0), 4);
    f.now = 5000;
    for (const char *c = "strasse"; *c; c++) type(f, (CRKey)*c);
    ASSERT_EQ(focused(f, 0), 5);
    type(f, 'x');
    f.now = 10000;
    type(f, 0xE9); /* é */
    ASSERT_EQ(focused(f, 0), 4);
}

static void test_space_performs_while_letters_add_up(void) {
    BehaviourLog *f = with_words();
    type(f, 'b');
    type(f, ' ');
    TOLD(f, "close 0, end performed, perform Back");
}

static void test_a_letter_chooses_in_the_menu_with_the_keys(void) {
    BehaviourLog *f = with_context(0, YES);
    type(f, CRKeyDown);
    type(f, CRKeyDown);
    type(f, CRKeyRight);
    told(f);
    type(f, 'm');
    ASSERT_EQ(focused(f, 1), 2);
    type(f, 'n'); /* not New of the menu before */
    ASSERT_EQ(focused(f, 1), 2);
    TOLD(f, "");
}

static void test_a_letter_scrolls_to_its_row(void) {
    BehaviourLog *f = with_long_menu();
    for (const char *c = "row"; *c; c++) type(f, (CRKey)*c);
    ASSERT_EQ(focused(f, 0), 0);
    [f.tracker replaceLayout:[f layoutOf:menu_of(@"Long", @[ @"A", @"B", @"C", @"D", @"E", @"F", @"G", @"H", @"I" ], f)]
                     atLevel:0
                        time:0];
    [f.tracker menuPlacedAtLevel:0 left:NO height:162];
    f.now = 5000;
    type(f, 'i');
    ASSERT_EQ(focused(f, 0), 8);
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, 3 * 26, 0);
}

static void test_a_letter_on_the_bar_without_the_keys_goes_to_the_title(void) {
    BehaviourLog *f = with_bar();
    type(f, KEY_F10);
    type(f, CRKeyRight); /* hides the keys */
    told(f);
    type(f, 'v');
    ASSERT_EQ(f.tracker.focusedBarItem, 2);
    type(f, 'x');
    ASSERT_EQ(f.tracker.focusedBarItem, 2);
    f.now = 5000;
    type(f, 'f');
    ASSERT_EQ(f.tracker.focusedBarItem, 0);
    TOLD(f, ""); /* nothing opens */
}

/* --- Tab --- */

static void test_tab_goes_along_the_bar(void) {
    BehaviourLog *f = with_bar();
    type_alt(f, 'f');
    told(f);
    ASSERT_TRUE(type(f, CRKeyTab));
    TOLD(f, "close 0, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 1);
    ASSERT_EQ(focused(f, 0), 0);
    /* Shift+Tab, by either of its keys, and around the end */
    down_with(f, CRKeyTab, NSEventModifierFlagShift);
    ASSERT_EQ(f.tracker.openBarItem, 0);
    down_with(f, CRKeyBackTab, NSEventModifierFlagShift);
    ASSERT_EQ(f.tracker.openBarItem, 2);
    /* on a row with a submenu, and in a submenu, too */
    told(f);
    type(f, CRKeyRight);
    type(f, CRKeyTab);
    TOLD(f, "open 1, close 1, close 0, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 0);
    type(f, CRKeyDown);
    type(f, CRKeyDown);
    type(f, CRKeyTab);
    ASSERT_EQ(f.tracker.openBarItem, 1);
    ASSERT_EQ(depth(f), 1);
}

/* --- The shortcuts of the program --- */

static void test_a_shortcut_closes_the_menus_and_performs_its_item(void) {
    BehaviourLog *f = with_submenu();
    NSMenuItem *save = [[NSMenuItem alloc] initWithTitle:@"Save" action:@selector(description) keyEquivalent:@"s"];
    f.shortcutItem = save;
    ASSERT_TRUE(down_with(f, 's', CTRL));
    TOLD(f, "shortcut s, close 1, close 0, end performed, perform Save");
    up(f, 's');
    TOLD(f, "");
    ASSERT_TRUE(!f.tracker.active);
    /* a key without a modifier too, and in a context menu */
    f = with_context(0, YES);
    f.shortcutItem = save;
    told(f);
    down_with(f, CRKeyF1 + 4, 0);
    TOLD(f, "shortcut F5, close 0, end performed, perform Save");
}

static void test_a_shortcut_of_no_item_does_nothing(void) {
    BehaviourLog *f = with_context(0, YES);
    told(f);
    ASSERT_TRUE(down_with(f, 's', CTRL));
    TOLD(f, "shortcut s");
    ASSERT_EQ(depth(f), 1);
    ASSERT_EQ(focused(f, 0), 0);
}

static void test_a_repeated_key_is_no_shortcut(void) {
    BehaviourLog *f = with_context(0, YES);
    f.shortcutItem = [[NSMenuItem alloc] initWithTitle:@"Save" action:@selector(description) keyEquivalent:@"s"];
    told(f);
    [f.tracker keyPressed:'s' flags:CTRL isRepeat:YES time:0];
    TOLD(f, "");
}

/* The keyboard is in the bar and no menu is open: after Escape, F10 or Alt */
static BehaviourLog *with_keys_in_bar(int how) {
    BehaviourLog *f = with_bar();
    if (how == 0) {
        click(f, item_at(f, 0, 0));
        type(f, CRKeyEscape);
    } else if (how == 1) {
        type(f, KEY_F10);
    } else {
        down_with(f, CRKeyOption, ALT);
        up(f, CRKeyOption);
    }
    told(f);
    return f;
}

static void test_a_shortcut_in_the_bar_performs_its_item(void) {
    NSMenuItem *save = [[NSMenuItem alloc] initWithTitle:@"Save" action:@selector(description) keyEquivalent:@"s"];
    const struct { CRKey key; NSEventModifierFlags flags; const char *told; } keys[] = {
        { 's', CTRL, "shortcut s, end performed, perform Save" },
        { 's', CTRL | ALT, "shortcut s, end performed, perform Save" },
        { 'x', ALT, "shortcut x, end performed, perform Save" }, /* no access key */
        { CRKeyF1 + 4, 0, "shortcut F5, end performed, perform Save" },
        { CRKeyF1 + 4, ALT, "shortcut F5, end performed, perform Save" },
    };
    for (int how = 0; how < 3; how++) {
        for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
            BehaviourLog *f = with_keys_in_bar(how);
            ASSERT_TRUE(f.tracker.active);
            f.shortcutItem = save;
            ASSERT_TRUE(down_with(f, keys[i].key, keys[i].flags));
            TOLD(f, keys[i].told);
            ASSERT_TRUE(!f.tracker.active);
        }
    }
}

static void test_other_keys_in_the_bar_are_no_shortcuts(void) {
    NSMenuItem *save = [[NSMenuItem alloc] initWithTitle:@"Save" action:@selector(description) keyEquivalent:@"s"];
    for (int how = 0; how < 3; how++) {
        BehaviourLog *f = with_keys_in_bar(how);
        /* of no item: the bar keeps the keyboard */
        ASSERT_TRUE(down_with(f, 's', CTRL));
        TOLD(f, "shortcut s");
        ASSERT_EQ(f.tracker.focusedBarItem, 0);
        f.shortcutItem = save;
        ASSERT_TRUE([f.tracker keyPressed:'s' flags:CTRL isRepeat:YES time:0]);
        type(f, 'x');
        type(f, CRKeyTab);
        type(f, CRKeyRight);
        TOLD(f, "");
        ASSERT_EQ(f.tracker.focusedBarItem, 1);
        /* the system's */
        ASSERT_TRUE(!down_with(f, CRKeyF1 + 3, ALT));
        ASSERT_TRUE(!down_with(f, ' ', ALT));
        TOLD(f, "");
        /* an access key goes first */
        down_with(f, 'v', ALT);
        TOLD(f, "open 0");
        ASSERT_EQ(f.tracker.openBarItem, 2);
    }
}

/* The row chosen before is still visible, 6 of them show */
static void test_page_keys_choose_a_row_of_a_list(void) {
    BehaviourLog *f = with_long(YES);
    type(f, CRKeyPageUp);
    ASSERT_EQ(focused(f, 0), 0);
    type(f, CRKeyPageDown);
    ASSERT_EQ(focused(f, 0), 5);
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, 0, 0);
    type(f, CRKeyPageDown);
    ASSERT_EQ(focused(f, 0), 10);
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, 5 * 26, 0);
    type(f, CRKeyEnd);
    ASSERT_EQ(focused(f, 0), 39);
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, 40 * 26 - 156, 0);
    type(f, CRKeyPageDown);
    ASSERT_EQ(focused(f, 0), 39);
    type(f, CRKeyPageUp);
    ASSERT_EQ(focused(f, 0), 34);
    type(f, CRKeyHome);
    ASSERT_EQ(focused(f, 0), 0);
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, 0, 0);
}

static void test_the_wheel_scrolls_and_highlights_what_comes_under_the_pointer(void) {
    BehaviourLog *f = with_long_menu();
    hover(f, 0, 0);
    ASSERT_EQ(highlighted(f, 0), 0);
    _CRModernMenuPlace place = row_at(f, 0, 0, 0);
    ASSERT_TRUE([f.tracker wheelTurnedBy:2 at:place time:0]);
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, 96, 0);
    ASSERT_EQ(highlighted(f, 0), 4); /* (from 104 to 130; the pointer is in the middle of the first row, now at 109) */
    ASSERT_EQ(focused(f, 0), -1);
    /* over nothing which scrolls it does nothing */
    told(f);
    [f.tracker wheelTurnedBy:2 at:window_at(0) time:0];
    TOLD(f, "");
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, 96, 0);
}

/* --- Keys on the bar --- */

static void test_alt_alone_goes_to_the_bar_and_shows_the_keys(void) {
    BehaviourLog *f = with_bar();
    ASSERT_TRUE(!down_with(f, CRKeyOption, ALT));
    TOLD(f, "");
    ASSERT_TRUE(up(f, CRKeyOption));
    TOLD(f, "begin");
    ASSERT_EQ(f.tracker.focusedBarItem, 0);
    ASSERT_STR_EQ([f.tracker.barAccessKeys componentsJoinedByString:@" "].UTF8String, "F E V");
    /* and again: back to the window */
    down_with(f, CRKeyOption, ALT);
    up(f, CRKeyOption);
    TOLD(f, "end menukey");
    ASSERT_EQ(f.tracker.focusedBarItem, -1);
    ASSERT_TRUE(f.tracker.barAccessKeys == nil);
}

static void test_f10_does_the_same_as_alt(void) {
    BehaviourLog *f = with_bar();
    ASSERT_TRUE(down_with(f, KEY_F10, 0));
    TOLD(f, "equivalent F10, begin");
    ASSERT_EQ(f.tracker.focusedBarItem, 0);
    ASSERT_TRUE(f.tracker.barAccessKeys != nil);
    down_with(f, KEY_F10, 0);
    TOLD(f, "end menukey");
    ASSERT_TRUE(!down_with(f, KEY_F10, NSEventModifierFlagShift)); /* that is the context menu */
}

static void test_alt_with_a_key_or_a_click_between_is_not_alone(void) {
    BehaviourLog *f = with_bar();
    down_with(f, CRKeyOption, ALT);
    down_with(f, 'x', ALT);
    up(f, 'x');
    ASSERT_TRUE(!up(f, CRKeyOption));
    down_with(f, CRKeyOption, ALT);
    down_with(f, CRKeyShift, ALT | NSEventModifierFlagShift); /* changes the keyboard layout */
    up(f, CRKeyShift);
    ASSERT_TRUE(!up(f, CRKeyOption));
    down_with(f, CRKeyControl, CTRL);
    down_with(f, CRKeyOption, CTRL | ALT); /* AltGr */
    ASSERT_TRUE(!up(f, CRKeyOption));
    down_with(f, CRKeyOption, ALT);
    ASSERT_TRUE(!press(f, LEFT_BUTTON, window_at(0)));
    release(f, LEFT_BUTTON, window_at(0));
    ASSERT_TRUE(!up(f, CRKeyOption));
    down_with(f, CRKeyOption, ALT);
    [f.tracker wheelTurnedBy:1 at:window_at(0) time:0];
    ASSERT_TRUE(!up(f, CRKeyOption));
    down_with(f, CRKeyOption, ALT); /* Alt+Tab: the window doesn't see the release */
    [f.tracker endSession];
    ASSERT_TRUE(!up(f, CRKeyOption));
    TOLD(f, "");
    /* a held Alt is pressed again and again */
    down_with(f, CRKeyOption, ALT);
    [f.tracker keyPressed:CRKeyOption flags:ALT isRepeat:YES time:0];
    ASSERT_TRUE(up(f, CRKeyOption));
    TOLD(f, "begin");
}

static void test_alt_goes_to_the_item_used_last(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 1, 0));
    press(f, LEFT_BUTTON, window_at(0));
    type(f, KEY_F10);
    ASSERT_EQ(f.tracker.focusedBarItem, 1);
}

static void test_alt_and_a_letter_opens_that_menu_with_its_keys(void) {
    BehaviourLog *f = with_bar();
    down_with(f, CRKeyOption, ALT);
    ASSERT_TRUE(down_with(f, 'e', ALT));
    TOLD(f, "equivalent e, begin, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 1);
    ASSERT_EQ(focused(f, 0), 0);
    ASSERT_STR_EQ([f.tracker.menus[0].accessKeys componentsJoinedByString:@" "].UTF8String, "U R");
    up(f, 'e');
    up(f, CRKeyOption); /* the release of this Alt ends nothing */
    TOLD(f, "");
    ASSERT_TRUE(f.tracker.active);
    /* a letter which no item has is the window's */
    f = with_bar();
    ASSERT_TRUE(!down_with(f, 'q', ALT));
    ASSERT_TRUE(!down_with(f, 'e', 0));
    ASSERT_TRUE(!down_with(f, 'e', ALT | CTRL));
    TOLD(f, "");
}

static void test_a_key_equivalent_of_the_program_goes_first(void) {
    BehaviourLog *f = with_bar();
    f.takesKeys = YES;
    ASSERT_TRUE(down_with(f, 'f', ALT));
    ASSERT_TRUE(down_with(f, KEY_F10, 0));
    TOLD(f, "equivalent f, equivalent F10");
    ASSERT_TRUE(!f.tracker.active);
}

static void test_left_and_right_on_the_bar_go_around_its_ends(void) {
    BehaviourLog *f = with_bar();
    type(f, KEY_F10);
    told(f);
    type(f, CRKeyLeft);
    ASSERT_EQ(f.tracker.focusedBarItem, 2);
    type(f, CRKeyRight);
    ASSERT_EQ(f.tracker.focusedBarItem, 0);
    type(f, CRKeyRight);
    ASSERT_EQ(f.tracker.focusedBarItem, 1);
    TOLD(f, ""); /* no menu opens */
}

static void test_down_enter_and_space_on_the_bar_open_with_the_first_row(void) {
    CRKey keys[] = { CRKeyDown, CRKeyReturn, ' ' };
    for (int i = 0; i < 3; i++) {
        BehaviourLog *f = with_bar();
        type(f, KEY_F10);
        told(f);
        type(f, keys[i]);
        TOLD(f, "open 0");
        ASSERT_EQ(focused(f, 0), 0);
        ASSERT_EQ(f.tracker.focusedBarItem, -1);
        ASSERT_EQ(f.tracker.openBarItem, 0);
    }
}

static void test_a_letter_on_the_bar_opens_the_item(void) {
    BehaviourLog *f = with_bar();
    type(f, KEY_F10);
    told(f);
    type(f, 'v');
    TOLD(f, "open 0");
    ASSERT_EQ(f.tracker.openBarItem, 2);
    ASSERT_TRUE(f.tracker.menus[0].accessKeys != nil);
}

static void test_a_letter_in_a_menu_performs_or_opens_the_row(void) {
    BehaviourLog *f = with_bar();
    type_alt(f, 'f');
    ASSERT_STR_EQ([f.tracker.menus[0].accessKeys componentsJoinedByString:@"|"].UTF8String, "N|O|R|||E");
    told(f);
    type(f, 's'); /* disabled */
    TOLD(f, "");
    type(f, 'r');
    TOLD(f, "open 1");
    ASSERT_EQ(focused(f, 1), 0);
    ASSERT_TRUE(f.tracker.menus[1].accessKeys != nil);
    type(f, 'b');
    TOLD(f, "close 1, close 0, end performed, perform b.txt");
}

static void test_the_arrows_and_the_mouse_hide_the_keys(void) {
    BehaviourLog *f = with_bar();
    type_alt(f, 'f');
    type(f, CRKeyDown);
    ASSERT_TRUE(f.tracker.menus[0].accessKeys == nil);
    ASSERT_TRUE(f.tracker.barAccessKeys == nil);
    told(f);
    type(f, 'n'); /* and then the letters perform nothing */
    TOLD(f, "");
    f = with_bar();
    type_alt(f, 'f');
    press(f, LEFT_BUTTON, row_at(f, 0, 4, 0));
    ASSERT_TRUE(f.tracker.menus[0].accessKeys == nil);
}

static void test_right_and_left_in_the_first_menu_change_the_menu(void) {
    BehaviourLog *f = with_bar();
    type_alt(f, 'f');
    told(f);
    type(f, CRKeyRight);
    TOLD(f, "close 0, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 1);
    ASSERT_EQ(focused(f, 0), 0);
    type(f, CRKeyLeft);
    type(f, CRKeyLeft);
    ASSERT_EQ(f.tracker.openBarItem, 2);
}

static void test_right_on_a_plain_row_of_a_submenu_goes_to_the_next_menu(void) {
    BehaviourLog *f = with_bar();
    type_alt(f, 'v');
    type(f, CRKeyRight);
    ASSERT_EQ(depth(f), 2);
    told(f);
    type(f, CRKeyRight);
    TOLD(f, "close 1, close 0, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 0);
}

static void test_escape_goes_back_step_by_step(void) {
    BehaviourLog *f = with_bar();
    type_alt(f, 'v');
    type(f, CRKeyRight);
    told(f);
    type(f, CRKeyEscape);
    TOLD(f, "close 1");
    ASSERT_EQ(focused(f, 0), 0);
    type(f, CRKeyEscape);
    TOLD(f, "close 0");
    ASSERT_EQ(f.tracker.focusedBarItem, 2);
    ASSERT_TRUE(f.tracker.active);
    type(f, CRKeyEscape);
    TOLD(f, "end escape");
}

static void test_alt_or_f10_with_a_menu_open_closes_everything(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    told(f);
    down_with(f, CRKeyOption, ALT);
    up(f, CRKeyOption);
    TOLD(f, "close 0, end menukey");
    f = with_context(0, NO);
    told(f);
    type(f, KEY_F10);
    TOLD(f, "close 0, end menukey");
}

static void test_a_press_ends_the_mode_of_the_bar_and_is_passed_on(void) {
    BehaviourLog *f = with_bar();
    type(f, KEY_F10);
    told(f);
    press(f, LEFT_BUTTON, window_at(300));
    TOLD(f, "end press pass"); /* no menu was open: nothing takes the press */
}

static void test_the_focus_frame_needs_the_keyboard(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    hover(f, 0, 0);
    ASSERT_EQ(focused(f, 0), -1);
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), 1);
    move(f, row_at(f, 0, 0, 5));
    ASSERT_EQ(focused(f, 0), -1);
}

static void test_the_program_can_open_a_menu_as_with_the_keyboard(void) {
    BehaviourLog *f = with_bar();
    ASSERT_TRUE([f.tracker openBarItem:1 time:0]);
    TOLD(f, "begin, open 0");
    ASSERT_EQ(focused(f, 0), 0);
    ASSERT_TRUE([f.tracker openBarItem:2 time:0]);
    TOLD(f, "close 0, open 0");
    ASSERT_TRUE(![f.tracker openBarItem:7 time:0]);
}

/* A row of the first menu, whatever else is open */
static void test_the_program_can_open_a_submenu_with_another_one_open(void) {
    BehaviourLog *f = with_bar();
    ASSERT_TRUE(![f.tracker openSubmenuOfRow:0 time:0]);
    [f.tracker openBarItem:2 time:0];
    ASSERT_TRUE([f.tracker openSubmenuOfRow:0 time:0]);
    told(f);
    ASSERT_TRUE([f.tracker openSubmenuOfRow:2 time:0]);
    TOLD(f, "close 1, open 1");
    ASSERT_EQ(f.tracker.menus[0].openRow, 2);
    ASSERT_TRUE([f.tracker openSubmenuOfRow:2 time:0]);
    TOLD(f, "");
    ASSERT_TRUE(![f.tracker openSubmenuOfRow:1 time:0]);
}

/* --- Menus with nothing in them --- */

static void test_a_menu_with_only_disabled_rows(void) {
    BehaviourLog *f = fixture();
    open_context(f, menu_of(@"Grey", @[ @"!One", @"!Two" ], f), 0, YES);
    TOLD(f, "begin, open 0");
    CRKey keys[] = { CRKeyDown, CRKeyUp, CRKeyHome, CRKeyEnd, CRKeyReturn, ' ', CRKeyRight, CRKeyLeft };
    for (int i = 0; i < 8; i++) {
        type(f, keys[i]);
        ASSERT_EQ(focused(f, 0), -1);
    }
    TOLD(f, "");
    type(f, CRKeyEscape);
    TOLD(f, "close 0, end escape");
}

static void test_an_empty_menu_does_not_open(void) {
    BehaviourLog *f = fixture();
    open_context(f, menu_of(@"Empty", @[], f), 0, YES);
    TOLD(f, "");
    ASSERT_TRUE(!f.tracker.active);

    NSArray<NSMenu *> *all = menus(f);
    set_bar(f, @[ all[0], menu_of(@"Empty", @[], f), all[1] ]);
    click(f, item_at(f, 1, 0));
    TOLD(f, "");
    ASSERT_TRUE(!f.tracker.active);
    /* the pointer on the way leaves the open one open */
    click(f, item_at(f, 0, 0));
    told(f);
    move(f, item_at(f, 1, 0));
    TOLD(f, "");
    ASSERT_EQ(f.tracker.openBarItem, 0);
    /* the keyboard goes to the item, and on from there */
    type(f, CRKeyRight);
    TOLD(f, "close 0");
    ASSERT_EQ(f.tracker.focusedBarItem, 1);
    type(f, CRKeyDown);
    TOLD(f, "");
    type(f, CRKeyRight);
    ASSERT_EQ(f.tracker.focusedBarItem, 2);
    type(f, CRKeyReturn);
    TOLD(f, "open 0");
}

static void test_an_empty_submenu_does_not_open(void) {
    BehaviourLog *f = fixture();
    NSMenu *menu = menu_of(@"Context", @[ @"Sub", @"Other" ], f);
    set_submenu(menu, 0, menu_of(@"Sub", @[], f));
    open_context(f, menu, 0, YES);
    told(f);
    type(f, CRKeyRight);
    click(f, row_at(f, 0, 0, 0));
    TOLD(f, "timer 400, timer off");
    ASSERT_EQ(opened(f, 0), -1);
    ASSERT_EQ(depth(f), 1);
}

static void test_a_bar_without_items(void) {
    BehaviourLog *f = fixture();
    set_bar(f, @[]);
    down_with(f, CRKeyOption, ALT);
    ASSERT_TRUE(!up(f, CRKeyOption));
    ASSERT_TRUE(!type(f, KEY_F10));
    ASSERT_TRUE(!press(f, LEFT_BUTTON, _CRModernMenuPlaceMake(_CRModernMenuPlaceBar, 0, NSMakePoint(20, 10))));
    f.tracker.barLayout = nil;
    ASSERT_TRUE(!type(f, KEY_F10));
    TOLD(f, "");
}

static void test_a_disabled_item_of_the_bar_is_passed_over(void) {
    BehaviourLog *f = fixture();
    NSMenu *bar = bar_menu(menus(f));
    [bar itemAtIndex:1].enabled = NO;
    f.tracker.barLayout = [[_CRModernMenuBarLayout alloc] initWithMenu:bar width:0 askDelegate:NO];
    click(f, item_at(f, 1, 0));
    TOLD(f, "");
    ASSERT_EQ(f.tracker.highlightedBarItem, -1);
    ASSERT_TRUE(!down_with(f, 'e', ALT));
    click(f, item_at(f, 0, 0));
    told(f);
    move(f, item_at(f, 1, 0));
    click(f, item_at(f, 1, 0));
    TOLD(f, "");
    type(f, CRKeyRight);
    ASSERT_EQ(f.tracker.openBarItem, 2);
}

static void test_the_item_for_what_does_not_fit_opens_its_rows(void) {
    BehaviourLog *f = with_bar();
    NSRect frame = f.tracker.barLayout.items[1].frame;
    f.tracker.barLayout = [f.tracker.barLayout layoutWithWidth:NSMaxX(frame) + 10];
    NSInteger last = (NSInteger)f.tracker.barLayout.items.count - 1;
    ASSERT_TRUE(f.tracker.barLayout.items[(NSUInteger)last].item == nil);
    click(f, item_at(f, last, 0));
    TOLD(f, "begin, open 0");
    ASSERT_TRUE(f.tracker.menus[0].menu == nil);
    click(f, row_at(f, 0, 0, 0));
    ASSERT_EQ(depth(f), 2);
}

/* --- The view of an item --- */

/* A view which can use the keys */
@interface BehaviourKeyView : NSView {
@public
    BOOL refuses;
}
@end
@implementation BehaviourKeyView
- (BOOL)acceptsFirstResponder { return !refuses; }
@end

/* 0 One, 1 the view, 2 Two; with a height of 24 */
static NSMenu *menu_with_view(BehaviourLog *f, SEL action) {
    NSMenu *menu = menu_of(@"Views", @[ @"One", @"Tags", @"Two" ], f);
    NSMenuItem *item = [menu itemAtIndex:1];
    item.view = [[BehaviourKeyView alloc] initWithFrame:NSMakeRect(0, 0, 60, 24)];
    item.action = action;
    item.enabled = YES;
    menu.autoenablesItems = NO;
    return menu;
}

static BehaviourLog *with_view(SEL action, BOOL keyboard) {
    BehaviourLog *f = fixture();
    open_context(f, menu_with_view(f, action), 0, keyboard);
    told(f);
    return f;
}

static BOOL moves_to(BehaviourLog *f, _CRModernMenuPlace place) { return [f.tracker pointerMovedTo:place time:f.now / 1000]; }

static void test_the_view_of_an_item_gets_the_pointer(void) {
    BehaviourLog *f = with_view(NULL, NO);
    ASSERT_TRUE(moves_to(f, row_at(f, 0, 0, -3)));
    ASSERT_TRUE(!moves_to(f, row_at(f, 0, 1, 0)));
    ASSERT_EQ(highlighted(f, 0), 1);
    ASSERT_TRUE(!f.tracker.itemViewHasPress);
    ASSERT_TRUE(moves_to(f, row_at(f, 0, 2, 0)));
    ASSERT_EQ(highlighted(f, 0), 2);
    /* a click performs nothing and closes nothing */
    ASSERT_TRUE(!press(f, LEFT_BUTTON, row_at(f, 0, 1, 0)));
    ASSERT_TRUE(f.tracker.itemViewHasPress);
    ASSERT_TRUE(!f.tracker.menus[0].pressed);
    /* until the release everything is the view's, and no other row lights up */
    ASSERT_TRUE(!moves_to(f, row_at(f, 0, 2, 0)));
    ASSERT_EQ(highlighted(f, 0), 1);
    ASSERT_TRUE(!release(f, LEFT_BUTTON, row_at(f, 0, 2, 0)));
    ASSERT_TRUE(!f.tracker.itemViewHasPress);
    ASSERT_EQ(highlighted(f, 0), 2);
    TOLD(f, "");
    /* a menu which does not scroll leaves it the wheel */
    ASSERT_TRUE(![f.tracker wheelTurnedBy:1 at:row_at(f, 0, 1, 0) time:0]);
    ASSERT_TRUE([f.tracker wheelTurnedBy:1 at:row_at(f, 0, 2, 0) time:0]);
}

static void test_a_release_on_the_view_of_an_item_is_the_views(void) {
    BehaviourLog *f = with_view(@selector(description), NO);
    hover(f, 0, 0);
    ASSERT_TRUE(press(f, LEFT_BUTTON, row_at(f, 0, 0, 0)));
    ASSERT_TRUE(!moves_to(f, row_at(f, 0, 1, 0)));
    ASSERT_TRUE(!release(f, LEFT_BUTTON, row_at(f, 0, 1, 0)));
    TOLD(f, "");
    ASSERT_EQ(depth(f), 1);

    /* the press which opened the menu */
    f = fixture();
    open_context(f, menu_with_view(f, NULL), RIGHT_BUTTON, NO);
    told(f);
    move(f, row_at(f, 0, 1, -10));
    ASSERT_TRUE(release(f, RIGHT_BUTTON, row_at(f, 0, 1, -10))); /* a click: it was not moved */
    f = fixture();
    open_context(f, menu_with_view(f, NULL), RIGHT_BUTTON, NO);
    told(f);
    move(f, row_at(f, 0, 1, -10));
    move(f, row_at(f, 0, 1, 10));
    ASSERT_TRUE(!release(f, RIGHT_BUTTON, row_at(f, 0, 1, 10)));
    TOLD(f, "");
}

static void test_the_keyboard_goes_through_the_view_of_an_item(void) {
    BehaviourLog *f = with_view(NULL, YES);
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), 1);
    type(f, CRKeyReturn); /* there is no action */
    TOLD(f, "");
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), 2);
    type(f, CRKeyEscape);
    TOLD(f, "close 0, end escape");

    f = with_view(@selector(description), YES);
    type(f, CRKeyDown);
    type(f, CRKeyReturn);
    TOLD(f, "close 0, end performed, perform Tags");
}

/* Where Down goes from the row One of a menu with this view in the row after it */
static NSInteger down_to(NSView *view) {
    BehaviourLog *f = fixture();
    NSMenu *menu = menu_with_view(f, @selector(description));
    [menu itemAtIndex:1].view = view;
    open_context(f, menu, 0, YES);
    type(f, CRKeyDown);
    NSInteger row = focused(f, 0);
    type(f, CRKeyEscape);
    return row;
}

static void test_the_keyboard_skips_a_view_which_cannot_use_it(void) {
    NSRect frame = NSMakeRect(0, 0, 60, 24);
    NSView *plain = [[NSView alloc] initWithFrame:frame];
    BehaviourKeyView *keys = [[BehaviourKeyView alloc] initWithFrame:frame];
    ASSERT_EQ(down_to(plain), 2);
    ASSERT_EQ(down_to(keys), 1);
    keys->refuses = YES;
    ASSERT_EQ(down_to(keys), 2);
    /* a view in it counts, if it shows and does something */
    [plain addSubview:keys];
    ASSERT_EQ(down_to(plain), 2);
    keys->refuses = NO;
    ASSERT_EQ(down_to(plain), 1);
    keys.hidden = YES;
    ASSERT_EQ(down_to(plain), 2);
    NSTextField *label = [NSTextField labelWithString:@"Tags"];
    [plain addSubview:label];
    ASSERT_EQ(down_to(plain), 2);
    NSSlider *slider = [[NSSlider alloc] initWithFrame:frame];
    [plain addSubview:slider];
    ASSERT_EQ(down_to(plain), 1);
    slider.enabled = NO;
    ASSERT_EQ(down_to(plain), 2);

    /* the other ways of the keyboard to the first and to the last row; the pointer still highlights it */
    BehaviourLog *f = fixture();
    NSMenu *menu = menu_with_view(f, @selector(description));
    [menu itemAtIndex:1].view = plain;
    NSMenuItem *one = [menu itemAtIndex:0], *two = [menu itemAtIndex:2];
    [menu removeItem:one];
    [menu removeItem:two];
    [menu addItem:one];
    [menu addItem:two]; /* the view, One, Two */
    open_context(f, menu, 0, YES);
    ASSERT_EQ(focused(f, 0), 1);
    type(f, CRKeyEnd);
    ASSERT_EQ(focused(f, 0), 2);
    type(f, CRKeyHome);
    ASSERT_EQ(focused(f, 0), 1);
    type(f, CRKeyUp);
    ASSERT_EQ(focused(f, 0), 2);
    moves_to(f, row_at(f, 0, 1, 0));
    moves_to(f, row_at(f, 0, 0, 0));
    ASSERT_EQ(highlighted(f, 0), 0);
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), 1);
}

/* The present choice of a list which the keyboard has opened: with such a view the first row stays chosen */
static void test_a_view_which_cannot_use_the_keyboard_is_not_chosen_by_it(void) {
    BehaviourLog *f = fixture();
    NSMenu *menu = menu_with_view(f, @selector(description));
    BehaviourKeyView *view = (BehaviourKeyView *)[menu itemAtIndex:1].view;
    open_context(f, menu, 0, YES);
    [f.tracker chooseRow:1 byKeyboard:YES];
    ASSERT_EQ(focused(f, 0), 1);
    view->refuses = YES;
    open_context(f, menu, 0, YES);
    [f.tracker chooseRow:1 byKeyboard:YES];
    ASSERT_EQ(focused(f, 0), 0);
    [f.tracker chooseRow:1 byKeyboard:NO];
    ASSERT_EQ(highlighted(f, 0), 1);
}

static void test_the_view_of_a_disabled_item(void) {
    BehaviourLog *f = fixture();
    NSMenu *menu = menu_with_view(f, NULL);
    [menu itemAtIndex:1].enabled = NO;
    open_context(f, menu, 0, NO);
    move(f, row_at(f, 0, 0, 0));
    ASSERT_TRUE(!moves_to(f, row_at(f, 0, 1, 0)));
    ASSERT_EQ(highlighted(f, 0), -1);
    ASSERT_TRUE(!press(f, LEFT_BUTTON, row_at(f, 0, 1, 0)));
    ASSERT_TRUE(!release(f, LEFT_BUTTON, row_at(f, 0, 1, 0)));
    type(f, CRKeyDown);
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), 2);
}

/* The other rows of a menu with such a view have their access keys, and what is typed is not for a field */
static void test_the_view_of_an_item_is_no_search_field(void) {
    BehaviourLog *f = fixture();
    NSArray<NSMenu *> *all = @[ menu_with_view(f, NULL) ];
    set_bar(f, all);
    type_alt(f, 'v');
    ASSERT_EQ(depth(f), 1);
    NSArray<NSString *> *keys = f.tracker.menus[0].accessKeys;
    ASSERT_EQ(keys.count, 3);
    ASSERT_TRUE(keys[0].length > 0 && keys[1].length == 0 && keys[2].length > 0);
    TOLD(f, "equivalent v, begin, open 0"); /* no "view 0.1" */
}

/* --- A row with a view: the search field --- */

static _CRModernMenuLayout *search_layout(NSArray<NSString *> *results) {
    NSMutableArray<_CRModernMenuRow *> *rows = [NSMutableArray array];
    [rows addObject:[_CRModernMenuRow rowWithView:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)] height:40]];
    for (NSString *title in results) {
        [rows addObject:[_CRModernMenuRow rowWithTitle:title path:nil shortcut:nil enabled:![title hasPrefix:@"!"]]];
    }
    return [[_CRModernMenuLayout alloc] initWithRows:rows options:kOptions];
}

static BehaviourLog *with_search(void) {
    BehaviourLog *f = fixture();
    [f.tracker openContextMenu:nil layout:search_layout(@[ @"One", @"Two" ]) button:0 byKeyboard:NO time:0];
    return f;
}

static void test_the_field_has_the_focus_when_its_menu_opens(void) {
    BehaviourLog *f = with_search();
    TOLD(f, "begin, open 0, view 0.0");
    ASSERT_EQ(focused(f, 0), -1);
    ASSERT_TRUE(f.tracker.menus[0].accessKeys == nil);
}

static void test_the_field_gets_what_is_typed(void) {
    BehaviourLog *f = with_search();
    told(f);
    CRKey keys[] = { 'a', ' ', 0x444, CRKeyBackspace, CRKeyDelete, CRKeyHome, CRKeyEnd };
    for (int i = 0; i < 7; i++) ASSERT_TRUE(!type(f, keys[i]));
    ASSERT_TRUE(!down_with(f, 'v', CTRL));
    ASSERT_TRUE(type(f, CRKeyReturn)); /* no row is chosen */
    ASSERT_TRUE(type(f, CRKeyTab));
    TOLD(f, "");
    /* also when a row is chosen, which is given up */
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), 1);
    ASSERT_TRUE(!type(f, 'b'));
    ASSERT_EQ(focused(f, 0), -1);
}

static void test_tab_does_nothing_in_the_menu_with_the_field(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    [f.tracker replaceLayout:search_layout(@[ @"One" ]) atLevel:0 time:0];
    told(f);
    ASSERT_TRUE(type(f, CRKeyTab));
    TOLD(f, "");
    ASSERT_EQ(f.tracker.openBarItem, 0);
}

static void test_the_field_keeps_the_shortcuts_of_a_text(void) {
    BehaviourLog *f = with_search();
    f.shortcutItem = [[NSMenuItem alloc] initWithTitle:@"Other" action:@selector(description) keyEquivalent:@"s"];
    told(f);
    for (const char *c = "acvxz"; *c; c++) ASSERT_TRUE(!down_with(f, (CRKey)*c, CTRL));
    ASSERT_TRUE(!down_with(f, CRKeyDelete, 0));
    /* with another layout: the key of C */
    _CRKeyLetters latin = { 1, { 'c' } };
    ASSERT_TRUE(![f.tracker keyPressed:0x441 otherLetters:latin flags:CTRL isRepeat:NO time:0]);
    TOLD(f, "");
    ASSERT_TRUE(down_with(f, 's', CTRL));
    TOLD(f, "shortcut s, close 0, end performed, perform Other");
    /* one which no item has may be the field's */
    f = with_search();
    ASSERT_TRUE(!down_with(f, CRKeyBackspace, CTRL));
    ASSERT_EQ(depth(f), 1);
}

static void test_the_other_letters_of_the_key_choose_a_row_after_the_typed_one(void) {
    BehaviourLog *f = fixture();
    open_context(f, menu_of(@"Two scripts", @[ @"Bench", @"Bear", @"\u0418\u043c\u044f" ], f), 0, NO); /* Имя */
    _CRKeyLetters b = { 1, { 'b' } }, e = { 1, { 'e' } }, a = { 1, { 'a' } };
    /* the key of B types и */
    [f.tracker keyPressed:0x438 otherLetters:b flags:0 isRepeat:NO time:0];
    ASSERT_EQ(focused(f, 0), 2);
    [f.tracker keyPressed:0x443 otherLetters:e flags:0 isRepeat:NO time:0.1];
    ASSERT_EQ(focused(f, 0), 0);
    [f.tracker keyPressed:0x444 otherLetters:a flags:0 isRepeat:NO time:0.2];
    ASSERT_EQ(focused(f, 0), 1);
}

static void test_left_and_right_are_the_fields_while_it_has_text(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    [f.tracker replaceLayout:search_layout(@[ @"One" ]) atLevel:0 time:0];
    f.tracker.viewHasText = YES;
    told(f);
    ASSERT_TRUE(!type(f, CRKeyLeft));
    ASSERT_TRUE(!type(f, CRKeyRight));
    TOLD(f, "");
    f.tracker.viewHasText = NO;
    ASSERT_TRUE(type(f, CRKeyRight));
    TOLD(f, "close 0, open 0");
}

static void test_up_and_down_go_from_the_field_to_the_rows_and_back(void) {
    BehaviourLog *f = with_search();
    int down[] = { 1, 2, -1, 1 };
    for (int i = 0; i < 4; i++) {
        ASSERT_TRUE(type(f, CRKeyDown));
        ASSERT_EQ(focused(f, 0), down[i]);
    }
    type(f, CRKeyUp);
    ASSERT_EQ(focused(f, 0), -1);
    type(f, CRKeyUp);
    ASSERT_EQ(focused(f, 0), 2);
    told(f);
    type(f, CRKeyReturn);
    TOLD(f, "close 0, end performed, perform Two");
}

static void test_escape_empties_the_field_first(void) {
    BehaviourLog *f = with_search();
    f.tracker.viewHasText = YES;
    told(f);
    type(f, CRKeyEscape);
    TOLD(f, "clear 0.0");
    type(f, CRKeyEscape);
    TOLD(f, "close 0, end escape");
}

static void test_the_rows_can_be_replaced_while_the_menu_is_open(void) {
    BehaviourLog *f = with_search();
    hover(f, 0, 1);
    type(f, CRKeyDown);
    told(f);
    [f.tracker replaceLayout:search_layout(@[ @"Three", @"Four", @"Five" ]) atLevel:0 time:0];
    TOLD(f, "layout 0 resize");
    ASSERT_EQ(focused(f, 0), -1);
    ASSERT_EQ(highlighted(f, 0), -1);
    move(f, row_at(f, 0, 1, 0)); /* the pointer lies still */
    ASSERT_EQ(highlighted(f, 0), -1);
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), 1);
    [f.tracker replaceLayout:search_layout(@[ @"!No results" ]) atLevel:0 time:0];
    type(f, CRKeyDown);
    ASSERT_EQ(focused(f, 0), -1);
    [f.tracker replaceLayout:search_layout(@[ @"!No results" ]) atLevel:3 time:0]; /* no such menu */
    ASSERT_EQ(depth(f), 1);
}

static void test_the_mouse_in_the_field_is_the_fields(void) {
    BehaviourLog *f = with_search();
    told(f);
    move(f, row_at(f, 0, 0, 0));
    ASSERT_TRUE(!press(f, LEFT_BUTTON, row_at(f, 0, 0, 0)));
    ASSERT_TRUE(![f.tracker pointerMovedTo:row_at(f, 0, 1, 0) time:0]); /* selects text */
    ASSERT_TRUE(!release(f, LEFT_BUTTON, row_at(f, 0, 1, 0)));
    ASSERT_TRUE([f.tracker pointerMovedTo:row_at(f, 0, 1, 5) time:0]);
    TOLD(f, "");
}

/* --- The end, and the order of what is told --- */

static void test_everything_ends_once_and_without_timers(void) {
    BehaviourLog *f = with_submenu();
    hover(f, 0, 1);
    told(f);
    [f.tracker endSession];
    TOLD(f, "close 1, close 0, timer off, end outside");
    [f.tracker endSession];
    fire(f, 5000);
    type(f, CRKeyReturn);
    release(f, LEFT_BUTTON, window_at(0));
    TOLD(f, "");
    ASSERT_EQ(f.ends, 1);
    ASSERT_EQ(depth(f), 0);
    ASSERT_EQ(f.tracker.openBarItem, -1);
}

static void test_the_delegates_hear_it_in_the_order_of_appkit(void) {
    BehaviourLog *f = with_bar();
    press(f, LEFT_BUTTON, item_at(f, 0, 0));
    release(f, LEFT_BUTTON, item_at(f, 0, 0));
    ASSERT_STR_EQ(told_all(f), "update File, begin, will File, open 0");
    move(f, row_at(f, 0, 2, 0));
    fire(f, 400);
    ASSERT_STR_EQ(told_all(f), "timer 400, update Recent, will Recent, open 1");
    move(f, item_at(f, 1, 0));
    ASSERT_STR_EQ(told_all(f), "update Edit, close 1, did Recent, close 0, did File, will Edit, open 0");
    click(f, row_at(f, 0, 0, 0));
    ASSERT_STR_EQ(told_all(f), "close 0, did Edit, end performed, perform Undo"); /* closed before the action */
    ASSERT_TRUE(!_CRMenuIsOpen());
}

static void test_the_action_runs_after_the_end_and_may_open_a_menu(void) {
    BehaviourLog *f = with_context(0, YES);
    told(f);
    __weak BehaviourLog *weak = f;
    NSMenu *next = menu_of(@"Next", @[ @"Cut" ], f);
    __block BOOL active = YES;
    f.whenPerforming = ^{
        active = weak.tracker.active;
        weak.whenPerforming = nil;
        open_context(weak, next, 0, YES);
    };
    type(f, CRKeyReturn);
    ASSERT_TRUE(!active);
    TOLD(f, "close 0, end performed, perform New, begin, open 0");
    ASSERT_EQ(depth(f), 1);
}

static void test_input_while_a_menu_opens_waits_until_it_is_open(void) {
    BehaviourLog *f = with_bar();
    __weak BehaviourLog *weak = f;
    f.whenOpening = ^{ [weak.tracker endSession]; }; /* the session breaks */
    press(f, LEFT_BUTTON, item_at(f, 0, 0));
    TOLD(f, "begin, open 0, close 0, end outside");
    ASSERT_TRUE(!f.tracker.active);
}

static void test_what_cannot_be_opened(void) {
    BehaviourLog *f = with_bar();
    f.refusesInput = YES;
    press(f, LEFT_BUTTON, item_at(f, 0, 0));
    TOLD(f, "");
    ASSERT_TRUE(!type(f, KEY_F10));
    told(f);
    f.refusesInput = NO;
    f.refusesWindows = YES;
    press(f, LEFT_BUTTON, item_at(f, 0, 0));
    ASSERT_STR_EQ(told_all(f), "update File, begin, will File, did File, end notopened");
    /* a submenu: the rest stays */
    f = with_context(0, YES);
    type(f, CRKeyDown);
    type(f, CRKeyDown);
    f.refusesWindows = YES;
    type(f, CRKeyRight);
    ASSERT_EQ(depth(f), 1);
    ASSERT_EQ(opened(f, 0), -1);
    ASSERT_EQ(focused(f, 0), 2);
}

static void test_the_views_hear_only_of_changes(void) {
    BehaviourLog *f = with_bar();
    click(f, item_at(f, 0, 0));
    hover(f, 0, 0);
    int menu = f.stateChanges, bar = f.barChanges;
    for (int i = 0; i < 20; i++) move(f, row_at(f, 0, 0, i));
    ASSERT_EQ(f.stateChanges, menu);
    ASSERT_EQ(f.barChanges, bar);
    move(f, row_at(f, 0, 1, 0));
    ASSERT_EQ(f.stateChanges, menu + 1);
}

static void test_a_new_layout_of_the_bar_keeps_the_open_menu(void) {
    BehaviourLog *f = fixture();
    NSMenu *bar = bar_menu(menus(f));
    f.tracker.barLayout = [[_CRModernMenuBarLayout alloc] initWithMenu:bar width:0 askDelegate:NO];
    click(f, item_at(f, 1, 0));
    told(f);
    NSMenuItem *first = [bar itemAtIndex:0];
    [bar removeItem:first];
    f.tracker.barLayout = [[_CRModernMenuBarLayout alloc] initWithMenu:bar width:0 askDelegate:NO];
    TOLD(f, "");
    ASSERT_EQ(f.tracker.openBarItem, 0);
    [bar removeItemAtIndex:0];
    f.tracker.barLayout = [[_CRModernMenuBarLayout alloc] initWithMenu:bar width:0 askDelegate:NO];
    TOLD(f, "close 0, end outside");
}

static void test_the_events_of_a_window_are_understood(void) {
    BehaviourLog *f = with_bar();
    /* (as _CRWindowFlagsChanged makes it) */
    NSEvent *alt = [[NSEvent alloc] init];
    alt.type = NSEventTypeFlagsChanged;
    alt.keyCode = 58;
    alt.modifierFlags = ALT;
    [f.tracker keyEvent:alt time:0];
    alt.modifierFlags = 0;
    ASSERT_TRUE([f.tracker keyEvent:alt time:0]);
    TOLD(f, "begin");
    CRKey keys[] = { CRKeyDown, CRKeyEnd, CRKeyHome, CRKeyReturn };
    for (int i = 0; i < 4; i++) {
        ASSERT_TRUE([f.tracker keyEvent:_CRMakeKeyEvent(NSEventTypeKeyDown, keys[i], 0, 0) time:0]);
        ASSERT_TRUE([f.tracker keyEvent:_CRMakeKeyEvent(NSEventTypeKeyUp, keys[i], 0, 0) time:0]);
    }
    TOLD(f, "open 0, close 0, end performed, perform New");
    [f.tracker keyEvent:_CRMakeKeyEvent(NSEventTypeKeyDown, 'E', 0, ALT) time:0];
    TOLD(f, "equivalent e, begin, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 1);
    [f.tracker keyEvent:_CRMakeKeyEvent(NSEventTypeKeyDown, KEY_F10, 0, 0) time:0];
    TOLD(f, "close 0, end menukey");
}

/* --- Letters of another keyboard layout: the events of a key as the backend makes them, with its place --- */

/* The hardware key code of a scan code (set 1): what _crb_scan_code gives back */
#ifdef _WIN32
#define KEYCODE(scan) (scan)
#else
#define KEYCODE(scan) ((scan) + 8)
#endif
enum { PLACE_Q = 0x10, PLACE_E = 0x12, PLACE_R = 0x13, PLACE_O = 0x18, PLACE_A = 0x1E, PLACE_F = 0x21, PLACE_V = 0x2F,
       PLACE_B = 0x30 };

/* The key at this place of the keyboard, which types `letter` */
static BOOL type_at(BehaviourLog *f, unsigned place, unichar letter, NSEventModifierFlags flags) {
    BOOL used = [f.tracker keyEvent:_CRMakeKeyEvent(NSEventTypeKeyDown, letter, KEYCODE(place), flags) time:0];
    [f.tracker keyEvent:_CRMakeKeyEvent(NSEventTypeKeyUp, letter, KEYCODE(place), flags) time:0];
    return used;
}

static void test_alt_and_a_cyrillic_letter_finds_the_latin_key_of_its_place(void) {
    BehaviourLog *f = with_bar();
    ASSERT_TRUE(type_at(f, PLACE_F, u'а', ALT));
    /* the program is asked for both letters */
    TOLD(f, "equivalent а, equivalent f, begin, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 0);
    /* and on to another menu */
    ASSERT_TRUE(type_at(f, PLACE_V, u'м', ALT));
    TOLD(f, "close 0, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 2);

    f = with_bar();
    f.takesKeys = YES;
    ASSERT_TRUE(type_at(f, PLACE_F, u'а', ALT));
    TOLD(f, "equivalent а");
    ASSERT_TRUE(!f.tracker.active);
}

static void test_cyrillic_letters_while_the_keys_are_shown(void) {
    BehaviourLog *f = with_bar();
    type(f, KEY_F10);
    told(f);
    ASSERT_TRUE(type_at(f, PLACE_F, u'а', 0));
    TOLD(f, "open 0");
    ASSERT_EQ(f.tracker.openBarItem, 0);
    ASSERT_TRUE(type_at(f, PLACE_R, u'К', NSEventModifierFlagShift));
    TOLD(f, "open 1");
    ASSERT_TRUE(type_at(f, PLACE_B, u'и', 0));
    TOLD(f, "close 1, close 0, end performed, perform b.txt");
    /* not shown: nothing */
    f = with_bar();
    click(f, item_at(f, 0, 0));
    told(f);
    ASSERT_TRUE(type_at(f, PLACE_R, u'к', 0));
    TOLD(f, "");
}

static void test_the_typed_letter_goes_before_the_latin_one(void) {
    /* ф is at the place of A */
    BehaviourLog *f = fixture();
    set_bar(f, @[ menu_of(@"About", @[ @"One", @"Фон" ], f), menu_of(@"Фото", @[ @"About", @"Фильтр" ], f) ]);
    type_at(f, PLACE_A, u'ф', ALT);
    TOLD(f, "equivalent ф, begin, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 1);
    type_at(f, PLACE_A, u'ф', 0);
    TOLD(f, "close 0, end performed, perform Фильтр");
    /* a row which has it goes before an item of the bar with the Latin one */
    f = fixture();
    set_bar(f, @[ menu_of(@"About", @[ @"One", @"Фон" ], f), menu_of(@"View", @[ @"Фильтр" ], f) ]);
    type_at(f, PLACE_V, 'v', ALT);
    told(f);
    type_at(f, PLACE_A, u'ф', ALT);
    TOLD(f, "close 0, end performed, perform Фильтр");
}

static void test_a_letter_which_is_no_key_in_any_layout_does_nothing(void) {
    BehaviourLog *f = with_bar();
    ASSERT_TRUE(!type_at(f, PLACE_Q, u'й', ALT)); /* it is the window's */
    ASSERT_TRUE(!type_at(f, PLACE_F, u'а', 0));
    ASSERT_TRUE(!type_at(f, PLACE_F, u'а', ALT | CTRL));
    TOLD(f, "");
    type(f, KEY_F10);
    told(f);
    ASSERT_TRUE(type_at(f, PLACE_Q, u'й', 0));
    TOLD(f, "");
    ASSERT_EQ(f.tracker.focusedBarItem, 0);
    /* a Latin letter at the place of another one is only itself (Q of the French keyboard is where A is) */
    f = fixture();
    set_bar(f, @[ menu_of(@"About", @[ @"One" ], f) ]);
    ASSERT_TRUE(!type_at(f, PLACE_A, 'q', ALT));
    TOLD(f, "");
}

/* A Latin layout is active and the titles are Cyrillic: the letters come from the other installed layouts */
static void test_the_letters_of_the_other_layouts_are_tried_in_their_order(void) {
    BehaviourLog *f = fixture();
    NSArray<NSMenu *> *cyrillic = @[ menu_of(@"Файл", @[ @"Один", @"Фон" ], f), menu_of(@"Вид", @[ @"Два" ], f) ];
    set_bar(f, cyrillic);
    _CRKeyLetters ofA = { 2, { u'в', u'ф' } };
    ASSERT_TRUE(![f.tracker keyPressed:'a' flags:ALT isRepeat:NO time:0]);
    ASSERT_TRUE([f.tracker keyPressed:'a' otherLetters:ofA flags:ALT isRepeat:NO time:0]);
    TOLD(f, "equivalent a, equivalent в, begin, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 1);
    [f.tracker endSession];
    told(f);
    ofA = (_CRKeyLetters){ 2, { u'ы', u'Ф' } };
    ASSERT_TRUE([f.tracker keyPressed:'a' otherLetters:ofA flags:ALT isRepeat:NO time:0]);
    TOLD(f, "equivalent a, equivalent Ф, begin, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 0);
    /* a key without them has none of the key before */
    type(f, 'a');
    TOLD(f, "");
    [f.tracker keyPressed:'a' otherLetters:ofA flags:0 isRepeat:NO time:0];
    TOLD(f, "close 0, end performed, perform Фон");
}

static void test_the_field_gets_cyrillic_letters_too(void) {
    BehaviourLog *f = with_bar();
    type_alt(f, 'f');
    [f.tracker replaceLayout:search_layout(@[ @"One", @"Two" ]) atLevel:0 time:0];
    told(f);
    ASSERT_TRUE(f.tracker.barAccessKeys != nil);
    ASSERT_TRUE(!type_at(f, PLACE_O, u'щ', 0));
    ASSERT_TRUE(!type_at(f, PLACE_E, u'у', 0));
    TOLD(f, "");
    ASSERT_EQ(depth(f), 1);
    /* with Alt it is no text; the rows of such a menu have no keys, the bar has */
    ASSERT_TRUE(type_at(f, PLACE_O, u'щ', ALT));
    TOLD(f, "shortcut щ"); /* (a shortcut of the program it could be) */
    ASSERT_TRUE(type_at(f, PLACE_E, u'у', ALT));
    TOLD(f, "close 0, open 0");
    ASSERT_EQ(f.tracker.openBarItem, 1);
}

/* --- Alternate items --- */

static NSMenuItem *add_alternate(NSMenu *menu, NSString *title, NSEventModifierFlags mask) {
    NSMenuItem *item = add(menu, title);
    item.keyEquivalentModifierMask = mask;
    item.alternate = YES;
    return item;
}

/* 0 New, 1 Close / Alt: Close all, 2 Copy / Shift: Copy path, 3 More > (0 One) / Alt: Command, 4 On / Alt: Off (disabled),
   5 Plain / Alt: Sub > (0 Two), 6 Last */
static NSMenu *alternates_menu(BehaviourLog *f) {
    NSMenu *menu = menu_of(@"Alternates", @[ @"New", @"Close" ], f);
    add_alternate(menu, @"Close all", ALT);
    add(menu, @"Copy");
    add_alternate(menu, @"Path", SHIFT);
    add(menu, @"More");
    set_submenu(menu, menu.numberOfItems - 1, menu_of(@"More", @[ @"One" ], f));
    add_alternate(menu, @"Command", ALT);
    add(menu, @"On");
    add_alternate(menu, @"Off", ALT).enabled = NO;
    add(menu, @"Plain");
    add_alternate(menu, @"Sub", ALT);
    set_submenu(menu, menu.numberOfItems - 1, menu_of(@"Sub", @[ @"Two" ], f));
    add(menu, @"Last");
    return menu;
}

static BehaviourLog *with_alternates(BOOL keyboard) {
    BehaviourLog *f = fixture();
    open_context(f, alternates_menu(f), 0, keyboard);
    told(f);
    return f;
}

static const char *row_title(BehaviourLog *f, int level, int row) {
    return f.tracker.menus[(NSUInteger)level].layout.rows[(NSUInteger)row].title.UTF8String;
}

static void alt_down(BehaviourLog *f) { down_with(f, CRKeyOption, ALT); }
static void alt_up(BehaviourLog *f) { [f.tracker keyReleased:CRKeyOption flags:ALT time:f.now / 1000]; }

static void test_alt_shows_the_alternates_and_hides_them(void) {
    BehaviourLog *f = with_alternates(YES);
    ASSERT_EQ(f.tracker.menus[0].layout.rows.count, 7);
    hover(f, 0, 1);
    told(f);
    int changes = f.stateChanges;
    alt_down(f);
    TOLD(f, "layout 0"); /* the same size */
    ASSERT_TRUE(f.stateChanges > changes); /* the view gets its highlight again */
    ASSERT_STR_EQ(row_title(f, 0, 1), "Close all");
    ASSERT_STR_EQ(row_title(f, 0, 2), "Copy"); /* needs another key */
    ASSERT_EQ(highlighted(f, 0), 1);
    alt_up(f);
    TOLD(f, "layout 0"); /* the menu stays */
    ASSERT_EQ(depth(f), 1);
    ASSERT_STR_EQ(row_title(f, 0, 1), "Close");
    ASSERT_EQ(highlighted(f, 0), 1);
    down_with(f, CRKeyShift, SHIFT);
    ASSERT_STR_EQ(row_title(f, 0, 2), "Path");
    down_with(f, CRKeyOption, SHIFT | ALT); /* exactly the keys of an alternate */
    ASSERT_STR_EQ(row_title(f, 0, 2), "Copy");
    ASSERT_STR_EQ(row_title(f, 0, 1), "Close");
}

static void test_a_row_chosen_by_the_keyboard_changes_too(void) {
    BehaviourLog *f = with_alternates(YES);
    type(f, CRKeyDown);
    alt_down(f);
    ASSERT_EQ(focused(f, 0), 1);
    ASSERT_STR_EQ(row_title(f, 0, 1), "Close all");
    /* the arrows go on while it is held */
    ASSERT_TRUE(down_with(f, CRKeyDown, ALT));
    ASSERT_EQ(focused(f, 0), 2);
    ASSERT_TRUE(down_with(f, CRKeyUp, ALT));
    ASSERT_EQ(focused(f, 0), 1);
    alt_up(f);
    ASSERT_EQ(depth(f), 1);
    ASSERT_EQ(focused(f, 0), 1);
}

static void test_alt_alone_closes_a_menu_without_alternates_for_it(void) {
    BehaviourLog *f = with_context(0, YES);
    told(f);
    alt_down(f);
    alt_up(f);
    TOLD(f, "close 0, end menukey");
    /* one which has them only for Shift */
    f = fixture();
    NSMenu *menu = menu_of(@"Shift", @[ @"Copy" ], f);
    add_alternate(menu, @"Path", SHIFT);
    open_context(f, menu, 0, NO);
    told(f);
    alt_down(f);
    alt_up(f);
    TOLD(f, "close 0, end menukey");
    /* in any of the open menus: the one before has them */
    f = with_alternates(NO);
    click(f, row_at(f, 0, 3, 0));
    ASSERT_EQ(depth(f), 2);
    alt_down(f);
    alt_up(f);
    ASSERT_EQ(depth(f), 1); /* (Command has no submenu) */
}

static void test_a_click_performs_what_shows_at_the_press(void) {
    BehaviourLog *f = with_alternates(NO);
    hover(f, 0, 1);
    alt_down(f);
    told(f);
    press(f, LEFT_BUTTON, row_at(f, 0, 1, 0));
    alt_up(f); /* before the button */
    ASSERT_STR_EQ(row_title(f, 0, 1), "Close");
    release(f, LEFT_BUTTON, row_at(f, 0, 1, 0));
    TOLD(f, "layout 0, close 0, end performed, perform Close all");
    f = with_alternates(NO);
    press(f, LEFT_BUTTON, row_at(f, 0, 1, 0));
    alt_down(f);
    release(f, LEFT_BUTTON, row_at(f, 0, 1, 0));
    TOLD(f, "layout 0, close 0, end performed, perform Close");
    /* a disabled one does not lend its place to the other */
    f = with_alternates(NO);
    alt_down(f);
    told(f);
    press(f, LEFT_BUTTON, row_at(f, 0, 4, 0));
    alt_up(f);
    release(f, LEFT_BUTTON, row_at(f, 0, 4, 0));
    TOLD(f, "layout 0");
    ASSERT_EQ(depth(f), 1);
}

static void test_a_press_which_opened_the_menu_performs_what_shows_at_the_release(void) {
    BehaviourLog *f = fixture();
    open_context(f, alternates_menu(f), RIGHT_BUTTON, NO);
    alt_down(f);
    hover(f, 0, 1);
    move(f, row_at(f, 0, 1, 20));
    told(f);
    release(f, RIGHT_BUTTON, row_at(f, 0, 1, 20));
    TOLD(f, "close 0, end performed, perform Close all");
}

static void test_enter_performs_what_shows_at_its_press_once(void) {
    CRKey keys[] = { CRKeyReturn, CRKeyKeypadEnter };
    for (int i = 0; i < 2; i++) {
        BehaviourLog *f = with_alternates(YES);
        type(f, CRKeyDown);
        alt_down(f);
        told(f);
        ASSERT_TRUE(down_with(f, keys[i], ALT));
        alt_up(f);
        TOLD(f, "layout 0"); /* and nothing closes */
        [f.tracker keyReleased:keys[i] flags:0 time:0];
        TOLD(f, "close 0, end performed, perform Close all");
        [f.tracker keyReleased:keys[i] flags:0 time:0];
        TOLD(f, "");
    }
    /* the other way round, and with Space */
    BehaviourLog *f = with_alternates(YES);
    type(f, CRKeyDown);
    down_with(f, ' ', 0);
    alt_down(f);
    told(f);
    up(f, ' ');
    TOLD(f, "close 0, end performed, perform Close");
    f = with_alternates(YES);
    type(f, CRKeyDown);
    type(f, CRKeyDown);
    down_with(f, CRKeyShift, SHIFT);
    told(f);
    down_with(f, ' ', SHIFT);
    [f.tracker keyReleased:CRKeyShift flags:SHIFT time:0];
    up(f, ' ');
    TOLD(f, "layout 0, close 0, end performed, perform Path");
}

static void test_alt_with_space_and_f4_stay_with_the_system(void) {
    BehaviourLog *f = with_alternates(YES);
    alt_down(f);
    ASSERT_TRUE(!down_with(f, ' ', ALT));
    ASSERT_TRUE(!down_with(f, CRKeyF1 + 3, ALT));
    ASSERT_TRUE(!down_with(f, CRKeyEscape, ALT));
    ASSERT_EQ(depth(f), 1);
}

/* The view of an alternate is in the way of the keyboard only while it shows, and only if it can use the keys */
static void test_the_keyboard_and_the_view_of_an_alternate(void) {
    for (int usable = 0; usable < 2; usable++) {
        BehaviourLog *f = fixture();
        NSMenu *menu = menu_of(@"Views", @[ @"One", @"Two", @"Three" ], f);
        BehaviourKeyView *view = [[BehaviourKeyView alloc] initWithFrame:NSMakeRect(0, 0, 60, 24)];
        view->refuses = !usable;
        add_alternate(menu, @"Tags", ALT).view = view;
        open_context(f, menu, 0, YES);
        type(f, CRKeyEnd);
        ASSERT_EQ(focused(f, 0), 2);
        type(f, CRKeyHome);
        alt_down(f);
        down_with(f, CRKeyEnd, ALT);
        ASSERT_EQ(focused(f, 0), usable ? 2 : 1);
        down_with(f, CRKeyHome, ALT);
        down_with(f, CRKeyUp, ALT);
        ASSERT_EQ(focused(f, 0), usable ? 2 : 1);
    }
}

static void test_a_disabled_alternate_can_not_be_chosen(void) {
    BehaviourLog *f = with_alternates(NO);
    hover(f, 0, 4);
    ASSERT_EQ(highlighted(f, 0), 4);
    alt_down(f);
    ASSERT_STR_EQ(row_title(f, 0, 4), "Off");
    ASSERT_EQ(highlighted(f, 0), -1);
    alt_up(f); /* and the pointer has not moved */
    ASSERT_EQ(highlighted(f, 0), 4);
    /* by the keyboard it keeps its place, but performs nothing */
    f = with_alternates(YES);
    type(f, CRKeyEnd);
    type(f, CRKeyUp);
    type(f, CRKeyUp);
    ASSERT_EQ(focused(f, 0), 4);
    alt_down(f);
    told(f);
    down_with(f, CRKeyReturn, ALT);
    up(f, CRKeyReturn);
    TOLD(f, "");
    ASSERT_EQ(depth(f), 1);
    down_with(f, CRKeyDown, ALT);
    ASSERT_EQ(focused(f, 0), 5);
    down_with(f, CRKeyUp, ALT); /* over the disabled one */
    ASSERT_EQ(focused(f, 0), 3);
}

static void test_the_submenu_is_that_of_the_item_which_shows(void) {
    BehaviourLog *f = with_alternates(NO);
    hover(f, 0, 3);
    fire(f, 400);
    ASSERT_EQ(opened(f, 0), 3);
    told(f);
    alt_down(f); /* Command has none */
    TOLD(f, "close 1, layout 0");
    ASSERT_EQ(opened(f, 0), -1);
    alt_up(f); /* it opens again, the pointer is still there */
    TOLD(f, "layout 0, timer 800");
    fire(f, 800);
    TOLD(f, "open 1");
    /* the alternate has one */
    f = with_alternates(YES);
    type(f, CRKeyEnd);
    type(f, CRKeyUp);
    alt_down(f);
    told(f);
    ASSERT_TRUE(down_with(f, CRKeyRight, ALT));
    TOLD(f, "open 1");
    ASSERT_STR_EQ(row_title(f, 1, 0), "Two");
    alt_up(f);
    TOLD(f, "close 1, layout 0");
}

static void test_a_menu_which_opens_shows_what_is_held(void) {
    BehaviourLog *f = fixture();
    f.tracker.modifiers = ALT;
    open_context(f, alternates_menu(f), 0, NO);
    ASSERT_STR_EQ(row_title(f, 0, 1), "Close all");
    f.tracker.modifiers = 0; /* as the pointer's events say it */
    ASSERT_STR_EQ(row_title(f, 0, 1), "Close");
    /* Control is there with the shortcuts of the program: it does not count */
    f.tracker.modifiers = ALT | CTRL;
    ASSERT_STR_EQ(row_title(f, 0, 1), "Close all");
    /* and the end of the session forgets it: no release may be seen */
    [f.tracker endSession];
    open_context(f, alternates_menu(f), 0, NO);
    ASSERT_STR_EQ(row_title(f, 0, 1), "Close");
}

static void test_alternates_in_a_menu_which_scrolls(void) {
    BehaviourLog *f = fixture();
    f.room = 160;
    open_context(f, alternates_menu(f), 0, YES);
    type(f, CRKeyEnd);
    CGFloat offset = f.tracker.menus[0].scrollOffset;
    ASSERT_TRUE(offset > 0);
    alt_down(f);
    ASSERT_STR_EQ(row_title(f, 0, 1), "Close all");
    ASSERT_DOUBLE_EQ(f.tracker.menus[0].scrollOffset, offset, 0);
    ASSERT_EQ(focused(f, 0), 6);
}

static void test_letters_choose_by_the_title_which_shows(void) {
    BehaviourLog *f = with_alternates(NO);
    type(f, 'p');
    ASSERT_EQ(focused(f, 0), 5);
    f.now = 5000;
    down_with(f, CRKeyShift, SHIFT);
    down_with(f, 'P', SHIFT);
    ASSERT_EQ(focused(f, 0), 2); /* Path */
}

/* The last test: each menu of all the tests before which was told to open was told to close too */
static void test_no_menu_counts_as_open_after_all_sessions(void) {
    end_last();
    ASSERT_TRUE(!_CRMenuIsOpen());
}

void run_modern_behaviour_tests(void) {
    RUN_TEST(test_a_press_on_the_bar_opens_and_not_the_release);
    RUN_TEST(test_a_menu_opened_by_the_pointer_has_no_chosen_row);
    RUN_TEST(test_the_bar_changes_to_another_menu_at_once);
    RUN_TEST(test_without_an_open_menu_the_bar_only_highlights);
    RUN_TEST(test_a_gap_between_the_items_changes_nothing);
    RUN_TEST(test_a_press_on_the_open_item_closes);
    RUN_TEST(test_a_press_which_brings_the_pointer_to_another_item_opens_it);
    RUN_TEST(test_press_drag_and_release_performs);
    RUN_TEST(test_drag_along_the_bar_and_release_leaves_the_last_menu_open);
    RUN_TEST(test_drag_from_the_bar_and_release_elsewhere_closes_the_menu);
    RUN_TEST(test_drag_from_the_bar_is_measured_in_the_window);
    RUN_TEST(test_an_item_without_a_menu_is_performed_by_a_click);
    RUN_TEST(test_a_click_on_a_row_performs_it_on_the_release);
    RUN_TEST(test_a_release_performs_the_row_under_the_pointer);
    RUN_TEST(test_a_drag_into_a_submenu_performs_there);
    RUN_TEST(test_a_release_after_a_drag_which_performs_nothing);
    RUN_TEST(test_a_press_in_a_menu_released_outside_closes_all_menus);
    RUN_TEST(test_the_press_which_opened_a_menu_released_outside);
    RUN_TEST(test_disabled_rows_and_separators_do_nothing);
    RUN_TEST(test_a_left_press_outside_only_closes);
    RUN_TEST(test_a_right_press_outside_closes_and_is_passed_on);
    RUN_TEST(test_the_right_button_is_as_the_left_one_in_the_menus);
    RUN_TEST(test_the_release_right_after_a_context_menu_opened_does_nothing);
    RUN_TEST(test_a_release_after_a_drag_in_a_context_menu_performs);
    RUN_TEST(test_a_context_menu_opened_by_the_keyboard_has_its_first_row_chosen);
    RUN_TEST(test_left_and_right_do_nothing_without_a_bar);
    RUN_TEST(test_escape_in_a_context_menu_ends_it);
    RUN_TEST(test_a_context_menu_ends_the_session_before);
    RUN_TEST(test_a_submenu_opens_when_the_pointer_rests_for_the_delay);
    RUN_TEST(test_the_delay_is_the_one_of_the_system);
    RUN_TEST(test_leaving_the_row_before_the_delay_opens_nothing);
    RUN_TEST(test_a_click_on_the_row_opens_its_submenu_at_once);
    RUN_TEST(test_a_submenu_closes_the_delay_after_the_pointer_went_to_another_row);
    RUN_TEST(test_each_row_on_the_way_begins_the_delay_anew);
    RUN_TEST(test_the_way_back_within_the_delay_keeps_the_submenu);
    RUN_TEST(test_the_row_stays_highlighted_while_the_pointer_is_in_its_submenu);
    RUN_TEST(test_from_one_submenu_to_another);
    RUN_TEST(test_the_pointer_in_an_inner_menu_keeps_all_menus_before_it);
    RUN_TEST(test_leaving_the_menus);
    RUN_TEST(test_from_the_row_to_a_separator_the_submenu_closes_after_the_delay);
    RUN_TEST(test_a_row_of_a_submenu_is_performed_with_all_menus_closed);
    RUN_TEST(test_a_search_result_may_open_a_submenu);
    RUN_TEST(test_a_pointer_which_lies_still_does_not_take_the_highlight_back);
    RUN_TEST(test_a_menu_which_opens_under_the_pointer_highlights_nothing);
    RUN_TEST(test_the_first_move_away_from_a_row_counts_after_its_submenu_opened);
    RUN_TEST(test_a_menu_which_scrolls_under_the_pointer_keeps_the_highlight);
    RUN_TEST(test_down_and_up_go_around_and_skip_what_cannot_be_chosen);
    RUN_TEST(test_the_keyboard_goes_on_from_the_row_with_the_pointer);
    RUN_TEST(test_enter_and_space_perform_on_the_release);
    RUN_TEST(test_a_held_enter_which_opened_a_menu_performs_nothing);
    RUN_TEST(test_another_key_takes_enter_back);
    RUN_TEST(test_a_row_can_be_chosen_when_the_menu_opens);
    RUN_TEST(test_right_opens_a_submenu_at_once_with_its_first_row);
    RUN_TEST(test_left_and_escape_close_a_submenu_and_go_to_its_row);
    RUN_TEST(test_the_keys_are_the_same_when_a_submenu_opened_to_the_left);
    RUN_TEST(test_right_in_a_submenu_opened_by_the_pointer_chooses_its_first_row);
    RUN_TEST(test_a_key_stops_the_timers);
    RUN_TEST(test_unknown_keys_and_tab_without_a_bar_are_used_up);
    RUN_TEST(test_home_end_and_the_page_keys_go_to_the_first_and_last_row);
    RUN_TEST(test_a_menu_without_room_scrolls);
    RUN_TEST(test_home_end_and_the_page_keys_scroll_a_long_menu_to_the_row);
    RUN_TEST(test_page_keys_choose_a_row_of_a_list);
    RUN_TEST(test_a_letter_chooses_the_first_row_which_begins_with_it);
    RUN_TEST(test_quick_letters_add_up_and_begin_anew_after_a_pause);
    RUN_TEST(test_letters_which_no_row_begins_with_change_nothing);
    RUN_TEST(test_case_and_accents_do_not_count_for_the_letters);
    RUN_TEST(test_space_performs_while_letters_add_up);
    RUN_TEST(test_a_letter_chooses_in_the_menu_with_the_keys);
    RUN_TEST(test_a_letter_scrolls_to_its_row);
    RUN_TEST(test_a_letter_on_the_bar_without_the_keys_goes_to_the_title);
    RUN_TEST(test_the_other_letters_of_the_key_choose_a_row_after_the_typed_one);
    RUN_TEST(test_tab_goes_along_the_bar);
    RUN_TEST(test_tab_does_nothing_in_the_menu_with_the_field);
    RUN_TEST(test_a_shortcut_closes_the_menus_and_performs_its_item);
    RUN_TEST(test_a_shortcut_of_no_item_does_nothing);
    RUN_TEST(test_a_repeated_key_is_no_shortcut);
    RUN_TEST(test_a_shortcut_in_the_bar_performs_its_item);
    RUN_TEST(test_other_keys_in_the_bar_are_no_shortcuts);
    RUN_TEST(test_the_field_keeps_the_shortcuts_of_a_text);
    RUN_TEST(test_the_wheel_scrolls_and_highlights_what_comes_under_the_pointer);
    RUN_TEST(test_alt_alone_goes_to_the_bar_and_shows_the_keys);
    RUN_TEST(test_f10_does_the_same_as_alt);
    RUN_TEST(test_alt_with_a_key_or_a_click_between_is_not_alone);
    RUN_TEST(test_alt_goes_to_the_item_used_last);
    RUN_TEST(test_alt_and_a_letter_opens_that_menu_with_its_keys);
    RUN_TEST(test_a_key_equivalent_of_the_program_goes_first);
    RUN_TEST(test_left_and_right_on_the_bar_go_around_its_ends);
    RUN_TEST(test_down_enter_and_space_on_the_bar_open_with_the_first_row);
    RUN_TEST(test_a_letter_on_the_bar_opens_the_item);
    RUN_TEST(test_a_letter_in_a_menu_performs_or_opens_the_row);
    RUN_TEST(test_the_arrows_and_the_mouse_hide_the_keys);
    RUN_TEST(test_right_and_left_in_the_first_menu_change_the_menu);
    RUN_TEST(test_right_on_a_plain_row_of_a_submenu_goes_to_the_next_menu);
    RUN_TEST(test_escape_goes_back_step_by_step);
    RUN_TEST(test_alt_or_f10_with_a_menu_open_closes_everything);
    RUN_TEST(test_a_press_ends_the_mode_of_the_bar_and_is_passed_on);
    RUN_TEST(test_the_focus_frame_needs_the_keyboard);
    RUN_TEST(test_the_program_can_open_a_menu_as_with_the_keyboard);
    RUN_TEST(test_the_program_can_open_a_submenu_with_another_one_open);
    RUN_TEST(test_a_menu_with_only_disabled_rows);
    RUN_TEST(test_an_empty_menu_does_not_open);
    RUN_TEST(test_an_empty_submenu_does_not_open);
    RUN_TEST(test_a_bar_without_items);
    RUN_TEST(test_a_disabled_item_of_the_bar_is_passed_over);
    RUN_TEST(test_the_item_for_what_does_not_fit_opens_its_rows);
    RUN_TEST(test_the_view_of_an_item_gets_the_pointer);
    RUN_TEST(test_a_release_on_the_view_of_an_item_is_the_views);
    RUN_TEST(test_the_keyboard_goes_through_the_view_of_an_item);
    RUN_TEST(test_the_keyboard_skips_a_view_which_cannot_use_it);
    RUN_TEST(test_a_view_which_cannot_use_the_keyboard_is_not_chosen_by_it);
    RUN_TEST(test_the_view_of_a_disabled_item);
    RUN_TEST(test_the_view_of_an_item_is_no_search_field);
    RUN_TEST(test_the_field_has_the_focus_when_its_menu_opens);
    RUN_TEST(test_the_field_gets_what_is_typed);
    RUN_TEST(test_left_and_right_are_the_fields_while_it_has_text);
    RUN_TEST(test_up_and_down_go_from_the_field_to_the_rows_and_back);
    RUN_TEST(test_escape_empties_the_field_first);
    RUN_TEST(test_the_rows_can_be_replaced_while_the_menu_is_open);
    RUN_TEST(test_the_mouse_in_the_field_is_the_fields);
    RUN_TEST(test_everything_ends_once_and_without_timers);
    RUN_TEST(test_the_delegates_hear_it_in_the_order_of_appkit);
    RUN_TEST(test_the_action_runs_after_the_end_and_may_open_a_menu);
    RUN_TEST(test_input_while_a_menu_opens_waits_until_it_is_open);
    RUN_TEST(test_what_cannot_be_opened);
    RUN_TEST(test_the_views_hear_only_of_changes);
    RUN_TEST(test_a_new_layout_of_the_bar_keeps_the_open_menu);
    RUN_TEST(test_the_events_of_a_window_are_understood);
    RUN_TEST(test_alt_and_a_cyrillic_letter_finds_the_latin_key_of_its_place);
    RUN_TEST(test_cyrillic_letters_while_the_keys_are_shown);
    RUN_TEST(test_the_typed_letter_goes_before_the_latin_one);
    RUN_TEST(test_a_letter_which_is_no_key_in_any_layout_does_nothing);
    RUN_TEST(test_the_letters_of_the_other_layouts_are_tried_in_their_order);
    RUN_TEST(test_the_field_gets_cyrillic_letters_too);
    RUN_TEST(test_alt_shows_the_alternates_and_hides_them);
    RUN_TEST(test_a_row_chosen_by_the_keyboard_changes_too);
    RUN_TEST(test_alt_alone_closes_a_menu_without_alternates_for_it);
    RUN_TEST(test_a_click_performs_what_shows_at_the_press);
    RUN_TEST(test_a_press_which_opened_the_menu_performs_what_shows_at_the_release);
    RUN_TEST(test_enter_performs_what_shows_at_its_press_once);
    RUN_TEST(test_alt_with_space_and_f4_stay_with_the_system);
    RUN_TEST(test_the_keyboard_and_the_view_of_an_alternate);
    RUN_TEST(test_a_disabled_alternate_can_not_be_chosen);
    RUN_TEST(test_the_submenu_is_that_of_the_item_which_shows);
    RUN_TEST(test_a_menu_which_opens_shows_what_is_held);
    RUN_TEST(test_alternates_in_a_menu_which_scrolls);
    RUN_TEST(test_letters_choose_by_the_title_which_shows);
    RUN_TEST(test_no_menu_counts_as_open_after_all_sessions);
}
