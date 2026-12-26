/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Menus of every kind in one window: the menu bar, a context menu, a popup button, the menus of text fields, a status
 * item. With ApeKitten the program asks for the menus which ApeKitten draws itself, so that they can be compared with
 * those of the system. The File, Edit and View menus have the rows of Notepad on Windows 11.
 *
 *   --system-menus    the menus of the system
 *   --opaque-menus    the modern menus without transparency
 *   --light, --dark   starts with this appearance, not with the one of the system
 *
 * What was done last is shown in the window, and printed:
 *
 *   ready: modern menus: in use; transparency: wanted
 *   action 1: File > New tab
 *   delegate 1: menuWillOpen: Menu with a delegate
 */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <string.h>

/* The switches of the modern menus are ApeKitten's own: macOS has no such header, and shows the menus of the system */
#if __has_include(<AppKit/CRModernMenu.h>)
#import <AppKit/CRModernMenu.h>
#define HAS_MODERN_MENUS 1
#else
#define HAS_MODERN_MENUS 0
#endif

static const NSEventModifierFlags kControl = NSEventModifierFlagControl;
static const NSEventModifierFlags kShift = NSEventModifierFlagShift;
static const NSEventModifierFlags kAlt = NSEventModifierFlagOption;

static NSString *functionKey(unichar key) {
    return [NSString stringWithCharacters:&key length:1];
}

static NSImage *symbol(NSString *name) {
    return [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
}

/* An icon with colours of its own, which no menu may tint */
static NSImage *colorIcon(void) {
    return [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        [[NSColor colorWithRed:0.90 green:0.30 blue:0.25 alpha:1.0] setFill];
        [[NSBezierPath bezierPathWithRect:NSMakeRect(1, 8, 7, 7)] fill];
        [[NSColor colorWithRed:0.25 green:0.65 blue:0.35 alpha:1.0] setFill];
        [[NSBezierPath bezierPathWithRect:NSMakeRect(8, 8, 7, 7)] fill];
        [[NSColor colorWithRed:0.20 green:0.45 blue:0.90 alpha:1.0] setFill];
        [[NSBezierPath bezierPathWithRect:NSMakeRect(1, 1, 7, 7)] fill];
        [[NSColor colorWithRed:0.95 green:0.75 blue:0.20 alpha:1.0] setFill];
        [[NSBezierPath bezierPathWithRect:NSMakeRect(8, 1, 7, 7)] fill];
        return YES;
    }];
}

/* The rows of a menu are enabled as the program says, not by looking for somebody who has the action */
static NSMenu *newMenu(NSString *title) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    menu.autoenablesItems = NO;
    return menu;
}

/* Where the context menu opens: the lower part of the window, up to its edges */
@interface ContextArea : NSView
@end

@implementation ContextArea

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    [[NSColor controlBackgroundColor] setFill];
    [[NSBezierPath bezierPathWithRect:self.bounds] fill];
    [[NSColor separatorColor] setStroke];
    [[NSBezierPath bezierPathWithRect:NSInsetRect(self.bounds, 0.5, 0.5)] stroke];

    NSDictionary *attributes = @{ NSFontAttributeName: [NSFont systemFontOfSize:13],
                                  NSForegroundColorAttributeName: [NSColor secondaryLabelColor] };
    NSString *text = @"Context menu: right click here, also near the edges";
    NSSize size = [text sizeWithAttributes:attributes];
    [text drawAtPoint:NSMakePoint((NSWidth(self.bounds) - size.width) / 2, (NSHeight(self.bounds) - size.height) / 2)
       withAttributes:attributes];
}

@end

@interface AppDelegate : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSTextField *modeLabel;
@property (nonatomic, strong) NSTextField *actionLabel;
@property (nonatomic, strong) NSTextField *delegateLabel;
@property (nonatomic, strong) NSMenu *changingMenu;
@property (nonatomic, strong) NSMenu *appearanceMenu;
@property (nonatomic, strong) NSMenuItem *hiddenItem;
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, assign) NSInteger actionCount;
@property (nonatomic, assign) NSInteger delegateCount;
@property (nonatomic, assign) NSInteger updateCount;
@property (nonatomic, assign) NSInteger appearanceTag;
@end

/* The rows of the Appearance menu */
enum { AppearanceSystem = 0, AppearanceLight = 1, AppearanceDark = 2 };

@implementation AppDelegate

/* --- What happened last --- */

- (void)reportAction:(NSString *)what {
    self.actionCount++;
    NSString *line = [NSString stringWithFormat:@"action %ld: %@", (long)self.actionCount, what];
    self.actionLabel.stringValue = line;
    printf("%s\n", line.UTF8String);
    fflush(stdout);
}

- (void)reportDelegate:(NSString *)message menu:(NSMenu *)menu {
    self.delegateCount++;
    NSString *line = [NSString stringWithFormat:@"delegate %ld: %@ %@", (long)self.delegateCount, message, menu.title];
    self.delegateLabel.stringValue = line;
    printf("%s\n", line.UTF8String);
    fflush(stdout);
}

- (NSString *)mode {
#if HAS_MODERN_MENUS
    const char *menus = CRModernMenusInUse() ? "in use" : "off";
    if (CRModernMenusEnabled() && !CRModernMenusInUse()) menus = "asked for, not available here";
    return [NSString stringWithFormat:@"modern menus: %s; transparency: %s", menus,
                                      CRModernMenuTransparencyEnabled() ? "wanted" : "not wanted"];
#else
    return @"menus of the system";
#endif
}

/* --- Making menus --- */

/* A row which reports itself. Its path ("View > Zoom > Zoom in") is what is reported. */
- (NSMenuItem *)add:(NSString *)title to:(NSMenu *)menu path:(NSString *)path {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(performItem:) keyEquivalent:@""];
    item.target = self;
    item.representedObject = [NSString stringWithFormat:@"%@ > %@", path, title];
    return item;
}

- (NSMenuItem *)add:(NSString *)title to:(NSMenu *)menu path:(NSString *)path key:(NSString *)key
          modifiers:(NSEventModifierFlags)modifiers {
    NSMenuItem *item = [self add:title to:menu path:path];
    item.keyEquivalent = key;
    item.keyEquivalentModifierMask = modifiers;
    return item;
}

/* A row with a check mark which each choice switches */
- (NSMenuItem *)addToggle:(NSString *)title to:(NSMenu *)menu path:(NSString *)path on:(BOOL)on {
    NSMenuItem *item = [self add:title to:menu path:path];
    item.action = @selector(toggleItem:);
    item.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    return item;
}

- (NSMenu *)addSubmenu:(NSString *)title to:(NSMenu *)menu {
    NSMenuItem *item = [menu addItemWithTitle:title action:NULL keyEquivalent:@""];
    item.submenu = newMenu(title);
    return item.submenu;
}

/* --- The menu bar --- */

- (void)addFileMenuTo:(NSMenu *)bar {
    NSString *path = @"File";
    NSMenu *menu = [self addSubmenu:path to:bar];
    [self add:@"New tab" to:menu path:path key:@"n" modifiers:kControl];
    [self add:@"New window" to:menu path:path key:@"n" modifiers:kControl | kShift];
    [self add:@"New Markdown tab" to:menu path:path];
    [self add:@"Open" to:menu path:path key:@"o" modifiers:kControl];
    NSMenu *recent = [self addSubmenu:@"Recent" to:menu];
    [self add:@"No recent files" to:recent path:@"File > Recent"].enabled = NO;
    [self add:@"Save" to:menu path:path key:@"s" modifiers:kControl];
    [self add:@"Save as" to:menu path:path key:@"s" modifiers:kControl | kShift];
    [self add:@"Save all" to:menu path:path key:@"s" modifiers:kControl | kAlt];
    [menu addItem:[NSMenuItem separatorItem]];
    [self add:@"Page setup" to:menu path:path];
    [self add:@"Print" to:menu path:path key:@"p" modifiers:kControl];
    [menu addItem:[NSMenuItem separatorItem]];
    [self add:@"Close tab" to:menu path:path key:@"w" modifiers:kControl];
    [self add:@"Close window" to:menu path:path key:@"w" modifiers:kControl | kShift];
    [self add:@"Exit" to:menu path:path].action = @selector(quit:);
}

- (void)addEditMenuTo:(NSMenu *)bar {
    NSString *path = @"Edit";
    NSMenu *menu = [self addSubmenu:path to:bar];
    [self add:@"Undo" to:menu path:path key:@"z" modifiers:kControl].enabled = NO;
    [menu addItem:[NSMenuItem separatorItem]];
    [self add:@"Cut" to:menu path:path key:@"x" modifiers:kControl].enabled = NO;
    [self add:@"Copy" to:menu path:path key:@"c" modifiers:kControl].enabled = NO;
    [self add:@"Paste" to:menu path:path key:@"v" modifiers:kControl].enabled = NO;
    [self add:@"Delete" to:menu path:path key:functionKey(NSDeleteFunctionKey) modifiers:0].enabled = NO;
    [menu addItem:[NSMenuItem separatorItem]];
    [self add:@"Clear formatting" to:menu path:path];
    [self add:@"Define with Bing" to:menu path:path key:@"e" modifiers:kControl];
    [menu addItem:[NSMenuItem separatorItem]];
    [self add:@"Find" to:menu path:path key:@"f" modifiers:kControl];
    [self add:@"Find next" to:menu path:path key:functionKey(NSF3FunctionKey) modifiers:0];
    [self add:@"Find previous" to:menu path:path key:functionKey(NSF3FunctionKey) modifiers:kShift];
    [self add:@"Replace" to:menu path:path key:@"h" modifiers:kControl];
    [self add:@"Go to" to:menu path:path key:@"g" modifiers:kControl];
    [menu addItem:[NSMenuItem separatorItem]];
    [self add:@"Select all" to:menu path:path key:@"a" modifiers:kControl];
    [self add:@"Time/Date" to:menu path:path key:functionKey(NSF5FunctionKey) modifiers:0];
    [menu addItem:[NSMenuItem separatorItem]];
    [self add:@"Font" to:menu path:path];
}

- (void)addViewMenuTo:(NSMenu *)bar {
    NSString *path = @"View";
    NSMenu *menu = [self addSubmenu:path to:bar];
    NSMenu *zoom = [self addSubmenu:@"Zoom" to:menu];
    [self add:@"Zoom in" to:zoom path:@"View > Zoom" key:@"+" modifiers:kControl];
    [self add:@"Zoom out" to:zoom path:@"View > Zoom" key:@"-" modifiers:kControl];
    [self add:@"Restore default zoom" to:zoom path:@"View > Zoom" key:@"0" modifiers:kControl];
    [self addToggle:@"Status bar" to:menu path:path on:YES];
    [self addToggle:@"Word wrap" to:menu path:path on:YES];
    NSMenu *markdown = [self addSubmenu:@"Markdown" to:menu];
    [self add:@"Formatted" to:markdown path:@"View > Markdown"];
    [self add:@"Syntax" to:markdown path:@"View > Markdown"];
    [menu itemWithTitle:@"Markdown"].enabled = NO;
}

- (void)addRowsMenuTo:(NSMenu *)bar {
    NSString *path = @"Rows";
    NSMenu *menu = [self addSubmenu:path to:bar];
    [self addToggle:@"Check mark" to:menu path:path on:YES];
    [self add:@"Icon" to:menu path:path].image = symbol(@"folder");
    [self addToggle:@"Check mark and icon" to:menu path:path on:YES].image = symbol(@"speaker.wave.2");
    [self add:@"Icon and shortcut" to:menu path:path key:@"i" modifiers:kControl | kShift].image =
        symbol(@"magnifyingglass");
    [self add:@"Icon in colour" to:menu path:path].image = colorIcon();
    [menu addItem:[NSMenuItem separatorItem]];

    [self add:@"Disabled" to:menu path:path].enabled = NO;
    NSMenuItem *disabled = [self addToggle:@"Disabled with check mark and icon" to:menu path:path on:YES];
    disabled.image = symbol(@"trash");
    disabled.enabled = NO;
    NSMenu *unreachable = [self addSubmenu:@"Disabled submenu" to:menu];
    [self add:@"Not to be reached" to:unreachable path:@"Rows > Disabled submenu"];
    [menu itemWithTitle:@"Disabled submenu"].enabled = NO;
    [menu addItem:[NSMenuItem separatorItem]];

    /* (menus of their own: the long title makes its menu as wide as the screen) */
    NSMenu *titles = [self addSubmenu:@"Titles" to:menu];
    [self add:@"Příliš žluťoučký kůň, Ærøskøbing, señor, Straße" to:titles path:@"Rows > Titles"];
    [self add:@"Українська, Ελληνικά, Հայերեն" to:titles path:@"Rows > Titles"];
    [self add:@"日本語, 简体中文, 한국어" to:titles path:@"Rows > Titles"];
    [self add:@"עברית, العربية" to:titles path:@"Rows > Titles"];
    [self add:@"Cut & paste, snake_case, <b>not bold</b>" to:titles path:@"Rows > Titles"];
    NSMenu *longTitle = [self addSubmenu:@"Long title" to:menu];
    [self add:@"A very long title, which goes on and on, so that it shows how wide a menu may become and what happens to "
              @"a text which does not fit on the screen, whatever its size is, in one line" to:longTitle
         path:@"Rows > Long title"];
    [self add:@"Short title" to:longTitle path:@"Rows > Long title"];
    [menu addItem:[NSMenuItem separatorItem]];

    self.hiddenItem = [self add:@"Hidden row" to:menu path:path];
    self.hiddenItem.hidden = YES;
    [self addToggle:@"Show the hidden row" to:menu path:path on:NO].action = @selector(toggleHiddenRow:);
}

- (void)addSubmenusMenuTo:(NSMenu *)bar {
    NSString *path = @"Submenus";
    NSMenu *menu = [self addSubmenu:path to:bar];

    NSMenu *first = [self addSubmenu:@"Level 1" to:menu];
    [self add:@"Row in level 1" to:first path:@"Submenus > Level 1"];
    NSMenu *second = [self addSubmenu:@"Level 2" to:first];
    [self add:@"Row in level 2" to:second path:@"Submenus > Level 1 > Level 2"];
    NSMenu *third = [self addSubmenu:@"Level 3" to:second];
    [self add:@"Row in level 3" to:third path:@"Submenus > Level 1 > Level 2 > Level 3"];
    [self add:@"Another row in level 3" to:third path:@"Submenus > Level 1 > Level 2 > Level 3"];

    NSMenu *longMenu = [self addSubmenu:@"Longer than the screen" to:menu];
    for (int i = 1; i <= 120; i++) {
        NSString *title = [NSString stringWithFormat:@"Row %d of 120", i];
        [self add:title to:longMenu path:@"Submenus > Longer than the screen"];
        if (i % 20 == 0 && i < 120) [longMenu addItem:[NSMenuItem separatorItem]];
    }

    self.changingMenu = [self addSubmenu:@"Other rows each time" to:menu];
    self.changingMenu.delegate = self;

    NSMenu *reported = [self addSubmenu:@"Menu with a delegate" to:menu];
    reported.delegate = self;
    [self add:@"Row" to:reported path:@"Submenus > Menu with a delegate"];
    NSMenu *inner = [self addSubmenu:@"Submenu with a delegate" to:reported];
    inner.delegate = self;
    [self add:@"Row" to:inner path:@"Submenus > Menu with a delegate > Submenu with a delegate"];
}

- (void)addAppearanceMenuTo:(NSMenu *)bar {
    NSString *path = @"Appearance";
    NSMenu *menu = self.appearanceMenu = [self addSubmenu:path to:bar];
    NSArray<NSString *> *titles = @[ @"System", @"Light", @"Dark" ];
    for (NSInteger tag = AppearanceSystem; tag <= AppearanceDark; tag++) {
        NSMenuItem *item = [self add:titles[(NSUInteger)tag] to:menu path:path];
        item.action = @selector(chooseAppearance:);
        item.tag = tag;
    }
#if HAS_MODERN_MENUS
    [menu addItem:[NSMenuItem separatorItem]];
    [self addToggle:@"Transparent menus" to:menu path:path on:CRModernMenuTransparencyEnabled()].action =
        @selector(toggleTransparency:);
#endif
}

- (void)addHelpMenuTo:(NSMenu *)bar {
    NSMenu *menu = [self addSubmenu:@"Help" to:bar];
    [self add:@"Contents" to:menu path:@"Help" key:functionKey(NSF1FunctionKey) modifiers:0];
    [self add:@"Keyboard shortcuts" to:menu path:@"Help"];
    [menu addItem:[NSMenuItem separatorItem]];
    [self add:@"About this sample" to:menu path:@"Help"];
    NSApp.helpMenu = menu;
}

- (void)buildMenuBar {
    NSMenu *bar = newMenu(@"Menu bar");
#if !HAS_MODERN_MENUS
    /* On macOS the first menu is always that of the application */
    NSMenu *application = [self addSubmenu:@"Application" to:bar];
    NSMenuItem *quit = [application addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
    quit.target = NSApp;
#endif
    [self addFileMenuTo:bar];
    [self addEditMenuTo:bar];
    [self addViewMenuTo:bar];
    [self addRowsMenuTo:bar];
    [self addSubmenusMenuTo:bar];
    [self addAppearanceMenuTo:bar];
    [self addHelpMenuTo:bar];
    NSApp.mainMenu = bar;
}

/* --- The other menus --- */

- (NSMenu *)contextMenu {
    NSString *path = @"Context menu";
    NSMenu *menu = newMenu(path);
    menu.delegate = self;
    [self add:@"Open" to:menu path:path].image = symbol(@"folder");
    [self add:@"Duplicate" to:menu path:path key:@"d" modifiers:kControl].image = symbol(@"doc.on.doc");
    [self add:@"Without an icon" to:menu path:path];
    [self addToggle:@"Bookmark" to:menu path:path on:YES].image = symbol(@"bookmark");
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenu *share = [self addSubmenu:@"Share" to:menu];
    [menu itemWithTitle:@"Share"].image = symbol(@"square.and.arrow.up");
    [self add:@"With a person" to:share path:@"Context menu > Share"].image = symbol(@"person");
    [self add:@"With everybody" to:share path:@"Context menu > Share"].image = symbol(@"globe");
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *remove = [self add:@"Delete" to:menu path:path];
    remove.image = symbol(@"trash");
    remove.enabled = NO;
    return menu;
}

/* (Linux: ApeKitten makes the item, but does not show it) */
- (void)makeStatusItem {
    NSString *path = @"Status item";
    NSMenu *menu = newMenu(path);
    [self add:@"Row" to:menu path:path];
    [self addToggle:@"Check mark" to:menu path:path on:YES];
    [menu addItem:[NSMenuItem separatorItem]];
    [self add:@"Exit" to:menu path:path].action = @selector(quit:);
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    self.statusItem.button.image = symbol(@"list.bullet");
    self.statusItem.button.toolTip = @"Modern Menu";
    self.statusItem.menu = menu;
}

/* --- Actions --- */

- (void)performItem:(NSMenuItem *)item {
    [self reportAction:item.representedObject];
}

- (void)toggleItem:(NSMenuItem *)item {
    item.state = item.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
    [self reportAction:[NSString stringWithFormat:@"%@ (%s)", item.representedObject,
                                                  item.state == NSControlStateValueOn ? "on" : "off"]];
}

- (void)toggleHiddenRow:(NSMenuItem *)item {
    [self toggleItem:item];
    self.hiddenItem.hidden = item.state != NSControlStateValueOn;
}

- (void)chooseAppearance:(NSMenuItem *)item {
    [self setAppearance:item.tag];
    [self reportAction:item.representedObject];
}

- (void)setAppearance:(NSInteger)tag {
    self.appearanceTag = tag;
    NSAppearance *appearance = nil;
    if (tag == AppearanceLight) appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    if (tag == AppearanceDark) appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSApp.appearance = appearance;
    for (NSInteger i = AppearanceSystem; i <= AppearanceDark; i++) {
        [self.appearanceMenu itemWithTag:i].state = i == tag ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

#if HAS_MODERN_MENUS
/* (the variable of the environment wins, so the check mark shows what holds) */
- (void)toggleTransparency:(NSMenuItem *)item {
    CRSetModernMenuTransparencyEnabled(!CRModernMenuTransparencyEnabled());
    BOOL on = CRModernMenuTransparencyEnabled();
    item.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    self.modeLabel.stringValue = [self mode];
    [self reportAction:[NSString stringWithFormat:@"%@ (%s)", item.representedObject, on ? "on" : "off"]];
}
#endif

- (void)chooseSize:(NSPopUpButton *)sender {
    [self reportAction:[NSString stringWithFormat:@"Popup button > %@", sender.titleOfSelectedItem]];
}

- (void)quit:(NSMenuItem *)item {
    [self reportAction:item.representedObject];
    [NSApp terminate:nil];
}

/* --- The delegate of menus --- */

/* Other rows each time: one to four of them, with the number of the update */
- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu != self.changingMenu) return;
    self.updateCount++;
    [menu removeAllItems];
    for (NSInteger i = 0; i <= self.updateCount % 4; i++) {
        [self add:[NSString stringWithFormat:@"Update %ld, row %ld", (long)self.updateCount, (long)i + 1] to:menu
             path:@"Submenus > Other rows each time"];
    }
}

- (void)menuWillOpen:(NSMenu *)menu {
    if (menu != self.changingMenu) [self reportDelegate:@"menuWillOpen:" menu:menu];
}

- (void)menuDidClose:(NSMenu *)menu {
    if (menu != self.changingMenu) [self reportDelegate:@"menuDidClose:" menu:menu];
}

/* --- The window --- */

- (NSTextField *)addLabel:(NSString *)text to:(NSView *)content {
    NSTextField *label = [NSTextField labelWithString:text];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:label];
    return label;
}

- (void)buildWindow {
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 680, 480)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.releasedWhenClosed = NO;
    self.window.title = @"Modern Menu";
    NSView *content = self.window.contentView;

    self.modeLabel = [self addLabel:[self mode] to:content];
    self.actionLabel = [self addLabel:@"action 0: none" to:content];
    self.delegateLabel = [self addLabel:@"delegate 0: none" to:content];

    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [popup addItemsWithTitles:@[ @"Small", @"Medium", @"Large", @"Extra large" ]];
    popup.target = self;
    popup.action = @selector(chooseSize:);
    popup.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:popup];

    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.stringValue = @"A text field with its own context menu";
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:field];

    NSScrollView *scroll = [NSTextView scrollableTextView];
    NSTextView *textView = scroll.documentView;
    textView.string = @"A text view with its own context menu.\nSecond line\nThird line";
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:scroll];

    ContextArea *area = [[ContextArea alloc] initWithFrame:NSZeroRect];
    area.menu = [self contextMenu];
    area.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:area];

    NSMutableArray<NSLayoutConstraint *> *constraints = [NSMutableArray array];
    NSView *above = nil;
    for (NSView *view in @[ self.modeLabel, self.actionLabel, self.delegateLabel ]) {
        [constraints addObjectsFromArray:@[
            above ? [view.topAnchor constraintEqualToAnchor:above.bottomAnchor constant:6]
                  : [view.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
            [view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
            [view.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        ]];
        above = view;
    }
    [constraints addObjectsFromArray:@[
        [popup.topAnchor constraintEqualToAnchor:above.bottomAnchor constant:12],
        [popup.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
        [popup.widthAnchor constraintEqualToConstant:140],
        [field.centerYAnchor constraintEqualToAnchor:popup.centerYAnchor],
        [field.leadingAnchor constraintEqualToAnchor:popup.trailingAnchor constant:12],
        [field.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [scroll.topAnchor constraintEqualToAnchor:popup.bottomAnchor constant:12],
        [scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
        [scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [scroll.heightAnchor constraintEqualToConstant:80],
        [area.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:12],
        [area.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [area.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [area.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [area.heightAnchor constraintGreaterThanOrEqualToConstant:120],
    ]];
    [NSLayoutConstraint activateConstraints:constraints];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [self buildMenuBar];
    [self buildWindow];
    [self makeStatusItem];
    [self setAppearance:self.appearanceTag];
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    printf("ready: %s\n", [self mode].UTF8String);
    fflush(stdout);
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

@end

static BOOL hasArgument(int argc, const char *argv[], const char *name) {
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], name) == 0) return YES;
    }
    return NO;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
#if HAS_MODERN_MENUS
        CRSetModernMenusEnabled(!hasArgument(argc, argv, "--system-menus"));
        CRSetModernMenuTransparencyEnabled(!hasArgument(argc, argv, "--opaque-menus"));
#endif
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];

        AppDelegate *delegate = [[AppDelegate alloc] init];
        if (hasArgument(argc, argv, "--light")) delegate.appearanceTag = AppearanceLight;
        if (hasArgument(argc, argv, "--dark")) delegate.appearanceTag = AppearanceDark;
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
