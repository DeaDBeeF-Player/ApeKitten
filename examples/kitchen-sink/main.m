/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Cocoa/Cocoa.h>

typedef struct {
    const char *title;
    const char *artist;
    const char *format;
    double r, g, b;
} TrackRow;

static const TrackRow kSampleTracks[] = {
    { "Time",                     "Pink Floyd",       "FLAC • 6:53", 0.25, 0.56, 0.95 },
    { "Paranoid Android",         "Radiohead",        "FLAC • 6:23", 0.90, 0.34, 0.34 },
    { "Teardrop",                 "Massive Attack",   "ALAC • 5:30", 0.24, 0.75, 0.55 },
    { "Midnight City",            "M83",              "MP3  • 4:03", 0.65, 0.42, 0.92 },
    { "Giorgio by Moroder",       "Daft Punk",        "FLAC • 9:04", 0.94, 0.66, 0.22 },
    { "Everything In Its Place",  "Radiohead",        "OPUS • 4:11", 0.20, 0.72, 0.82 }
};

static const NSInteger kSampleTrackCount = (NSInteger)(sizeof(kSampleTracks) / sizeof(kSampleTracks[0]));

static NSImage *makeCircleIcon(NSColor *fillColor, BOOL isNote) {
    return [NSImage imageWithSize:NSMakeSize(18, 18)
                          flipped:NO
                   drawingHandler:^BOOL(NSRect dstRect) {
        (void)dstRect;
        [fillColor setFill];
        NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1, 1, 16, 16)];
        [circle fill];

        [[NSColor whiteColor] setFill];
        if (isNote) {
            NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(5, 4, 5, 4)];
            [dot fill];
            NSBezierPath *stem = [NSBezierPath bezierPath];
            [stem moveToPoint:NSMakePoint(9.5, 6.0)];
            [stem lineToPoint:NSMakePoint(9.5, 13.5)];
            [stem lineToPoint:NSMakePoint(13.5, 12.0)];
            stem.lineWidth = 1.6;
            [[NSColor whiteColor] setStroke];
            [stem stroke];
        } else {
            NSBezierPath *inner = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6, 6, 6, 6)];
            [inner fill];
        }
        return YES;
    }];
}

@interface KitchenSinkDelegate : NSObject <NSApplicationDelegate, NSToolbarDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSTableView *tableView;
@property (nonatomic, strong) NSArray<NSImage *> *trackIcons;
@property (nonatomic, strong) NSImage *artistIcon;
@property (nonatomic, strong) NSImage *formatIcon;
@end

@implementation KitchenSinkDelegate

- (void)buildMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];

    NSMenuItem *fileRoot = [[NSMenuItem alloc] initWithTitle:@"File" action:NULL keyEquivalent:@""];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    NSMenuItem *openItem = [fileMenu addItemWithTitle:@"Open File..." action:@selector(openFileAction:) keyEquivalent:@"o"];
    openItem.target = self;
    [fileMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quitItem = [fileMenu addItemWithTitle:@"Quit" action:@selector(quitAction:) keyEquivalent:@"q"];
    quitItem.target = self;
    fileRoot.submenu = fileMenu;
    [mainMenu addItem:fileRoot];

    NSMenuItem *viewRoot = [[NSMenuItem alloc] initWithTitle:@"View" action:NULL keyEquivalent:@""];
    NSMenu *viewMenu = [[NSMenu alloc] initWithTitle:@"View"];
    NSMenuItem *colorItem = [viewMenu addItemWithTitle:@"Choose Color..." action:@selector(openColorPanelAction:) keyEquivalent:@"c"];
    colorItem.target = self;
    NSMenuItem *reloadItem = [viewMenu addItemWithTitle:@"Reload Table" action:@selector(reloadTableAction:) keyEquivalent:@"r"];
    reloadItem.target = self;
    viewRoot.submenu = viewMenu;
    [mainMenu addItem:viewRoot];

    NSMenuItem *helpRoot = [[NSMenuItem alloc] initWithTitle:@"Help" action:NULL keyEquivalent:@""];
    NSMenu *helpMenu = [[NSMenu alloc] initWithTitle:@"Help"];
    NSMenuItem *aboutItem = [helpMenu addItemWithTitle:@"About ApeKitten Showcase" action:@selector(showAlertAction:) keyEquivalent:@""];
    aboutItem.target = self;
    helpRoot.submenu = helpMenu;
    [mainMenu addItem:helpRoot];

    NSApp.mainMenu = mainMenu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;

    NSMutableArray<NSImage *> *icons = [NSMutableArray array];
    for (NSInteger i = 0; i < kSampleTrackCount; i++) {
        NSColor *c = [NSColor colorWithRed:kSampleTracks[i].r
                                     green:kSampleTracks[i].g
                                      blue:kSampleTracks[i].b
                                     alpha:1.0];
        [icons addObject:makeCircleIcon(c, YES)];
    }
    self.trackIcons = icons;
    self.artistIcon = makeCircleIcon([NSColor colorWithRed:0.35 green:0.40 blue:0.48 alpha:1.0], NO);
    self.formatIcon = makeCircleIcon([NSColor colorWithRed:0.22 green:0.58 blue:0.42 alpha:1.0], NO);

    [self buildMainMenu];

    NSRect frame = NSMakeRect(0, 0, 640, 440);
    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:NSWindowStyleMaskTitled |
                                                        NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskResizable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.title = @"ApeKitten Showcase";

    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"ShowcaseToolbar"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeLabelOnly; /* the items have no pictures */
    self.window.toolbar = toolbar;

    /* Root vertical stack */
    NSStackView *rootStack = [[NSStackView alloc] initWithFrame:frame];
    rootStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    rootStack.spacing = 10.0;
    rootStack.edgeInsets = NSEdgeInsetsMake(12, 14, 14, 14);

    /* Action buttons row */
    NSStackView *btnRow = [[NSStackView alloc] initWithFrame:NSZeroRect];
    btnRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    btnRow.spacing = 8.0;

    NSButton *openBtn = [NSButton buttonWithTitle:@"Open File..." target:self action:@selector(openFileAction:)];
    NSButton *colorBtn = [NSButton buttonWithTitle:@"Choose Color..." target:self action:@selector(openColorPanelAction:)];
    NSButton *alertBtn = [NSButton buttonWithTitle:@"Show Alert" target:self action:@selector(showAlertAction:)];

    [btnRow addArrangedSubview:openBtn];
    [btnRow addArrangedSubview:colorBtn];
    [btnRow addArrangedSubview:alertBtn];
    [rootStack addArrangedSubview:btnRow];

    /* Status label */
    self.statusLabel = [NSTextField labelWithString:@"Ready — click a button or select a track below."];
    [rootStack addArrangedSubview:self.statusLabel];

    /* Separator */
    NSBox *sep = [[NSBox alloc] initWithFrame:NSZeroRect];
    sep.boxType = NSBoxSeparator;
    [rootStack addArrangedSubview:sep];

    /* 3-column NSTableView with icons and text */
    self.tableView = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 600, 260)];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;

    NSTableColumn *trackCol = [[NSTableColumn alloc] initWithIdentifier:@"track"];
    trackCol.title = @"Track";
    trackCol.width = 240.0;
    [self.tableView addTableColumn:trackCol];

    NSTableColumn *artistCol = [[NSTableColumn alloc] initWithIdentifier:@"artist"];
    artistCol.title = @"Artist";
    artistCol.width = 180.0;
    [self.tableView addTableColumn:artistCol];

    NSTableColumn *formatCol = [[NSTableColumn alloc] initWithIdentifier:@"format"];
    formatCol.title = @"Format";
    formatCol.width = 120.0;
    [self.tableView addTableColumn:formatCol];

    [self.tableView reloadData];
    [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];

    /* no size of its own: it takes what the stack has left */
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.hasVerticalScroller = YES;
    scroll.documentView = self.tableView;
    [rootStack addArrangedSubview:scroll];

    self.window.contentView = rootStack;
    [self.window makeKeyAndOrderFront:nil];}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

/* --- Actions --- */

- (void)openFileAction:(id)sender {
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.title = @"Open File";
    panel.message = @"Choose a file to show its path.";
    panel.prompt = @"Choose";
    if ([panel runModal] == NSModalResponseOK && panel.URL) {
        self.statusLabel.stringValue = [NSString stringWithFormat:@"Selected file: %@", panel.URL.path];
    } else {
        self.statusLabel.stringValue = @"Open panel cancelled.";
    }
}

- (void)openColorPanelAction:(id)sender {
    (void)sender;
    NSColorPanel *cp = [NSColorPanel sharedColorPanel];
    cp.target = self;
    cp.action = @selector(colorChanged:);
    [cp orderFront:self];
    self.statusLabel.stringValue = @"Opened NSColorPanel.";
}

- (void)colorChanged:(id)sender {
    NSColorPanel *cp = (NSColorPanel *)sender;
    NSColor *c = cp.color;
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Picked color: rgba(%.2f, %.2f, %.2f, %.2f)",
                                    c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent];
}

- (void)showAlertAction:(id)sender {
    (void)sender;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"ApeKitten Showcase";
    alert.informativeText = @"One Objective-C AppKit program, built for macOS, Linux and Windows.";
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
}

- (void)reloadTableAction:(id)sender {
    (void)sender;
    [self.tableView reloadData];
    self.statusLabel.stringValue = @"Table reloaded.";
}

- (void)quitAction:(id)sender {
    [NSApp terminate:sender];
}

/* --- NSToolbarDelegate --- */

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"open", @"color", NSToolbarFlexibleSpaceItemIdentifier, @"about" ];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
    if ([itemIdentifier isEqualToString:@"open"]) {
        item.label = @"Open...";
        item.target = self;
        item.action = @selector(openFileAction:);
    } else if ([itemIdentifier isEqualToString:@"color"]) {
        item.label = @"Colors";
        item.target = self;
        item.action = @selector(openColorPanelAction:);
    } else if ([itemIdentifier isEqualToString:@"about"]) {
        item.label = @"About";
        item.target = self;
        item.action = @selector(showAlertAction:);
    }
    return item;
}

/* --- NSTableViewDataSource & Delegate --- */

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return kSampleTrackCount;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    (void)tableView;
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 18, 18)];
    iv.imageScaling = NSImageScaleProportionallyDown;

    NSString *text = @"";
    if ([tableColumn.identifier isEqualToString:@"track"]) {
        iv.image = self.trackIcons[(NSUInteger)row];
        text = [NSString stringWithUTF8String:kSampleTracks[row].title];
    } else if ([tableColumn.identifier isEqualToString:@"artist"]) {
        iv.image = self.artistIcon;
        text = [NSString stringWithUTF8String:kSampleTracks[row].artist];
    } else {
        iv.image = self.formatIcon;
        text = [NSString stringWithUTF8String:kSampleTracks[row].format];
    }

    NSTextField *lbl = [NSTextField labelWithString:text];
    cell.imageView = iv;
    lbl.lineBreakMode = NSLineBreakByTruncatingTail;
    cell.textField = lbl;
    [cell addSubview:iv];
    [cell addSubview:lbl];

    /* a table cell view does not place its picture and text: the program does */
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [iv.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
        [iv.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [iv.widthAnchor constraintEqualToConstant:18.0],
        [iv.heightAnchor constraintEqualToConstant:18.0],
        [lbl.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:6.0],
        [lbl.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor],
        [lbl.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    (void)notification;
    NSInteger r = self.tableView.selectedRow;
    if (r >= 0 && r < kSampleTrackCount) {
        self.statusLabel.stringValue = [NSString stringWithFormat:@"Selected: %s — %s",
                                        kSampleTracks[r].title, kSampleTracks[r].artist];
    }
}

@end

int main(int argc, const char *argv[]) {
    (void)argc; (void)argv;
    @autoreleasepool {
        [NSApplication sharedApplication];
        KitchenSinkDelegate *delegate = [[KitchenSinkDelegate alloc] init];
        NSApp.delegate = delegate;
        [NSApp run];
    }
    return 0;
}
