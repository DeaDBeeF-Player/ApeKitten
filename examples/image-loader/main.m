/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSTextField *urlField;
@property (nonatomic, strong) NSImageView *imageView;
@property (nonatomic, strong) NSProgressIndicator *spinner;
@property (nonatomic, strong) NSURLSessionDataTask *currentTask;
@end

@implementation AppDelegate

- (void)setupMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] init];

    NSMenuItem *appMenuItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:appMenuItem];
    NSMenu *appMenu = [[NSMenu alloc] init];
    [appMenu addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
    appMenuItem.submenu = appMenu;

    NSMenuItem *editMenuItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:editMenuItem];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    editMenuItem.submenu = editMenu;

    NSApp.mainMenu = mainMenu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;

    [self setupMainMenu];

    NSRect frame = NSMakeRect(0.0, 0.0, 640.0, 480.0);
    NSWindowStyleMask style = NSWindowStyleMaskTitled |
                              NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable |
                              NSWindowStyleMaskResizable;

    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:style
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.title = @"Image Loader";
    self.window.minSize = NSMakeSize(320.0, 240.0);

    NSView *contentView = self.window.contentView;

    // Label: "URL:"
    NSTextField *urlLabel = [NSTextField labelWithString:@"URL:"];
    urlLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [urlLabel setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [urlLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    // Editable URL text field
    self.urlField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.urlField.translatesAutoresizingMaskIntoConstraints = NO;
    self.urlField.placeholderString = @"https://example.com/image.png";
    self.urlField.editable = YES;
    self.urlField.selectable = YES;
    self.urlField.usesSingleLineMode = YES;
    self.urlField.cell.scrollable = YES;
    self.urlField.cell.wraps = NO;
    self.urlField.target = self;
    self.urlField.action = @selector(loadImageFromField:);
    [self.urlField setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    // Horizontal separator line
    NSBox *separator = [[NSBox alloc] initWithFrame:NSZeroRect];
    separator.translatesAutoresizingMaskIntoConstraints = NO;
    separator.boxType = NSBoxSeparator;

    // Image view (fit in bounds, resizable)
    self.imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
    self.imageView.translatesAutoresizingMaskIntoConstraints = NO;
    self.imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
    self.imageView.imageAlignment = NSImageAlignCenter;
    [self.imageView setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.imageView setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [self.imageView setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.imageView setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];

    // Loading spinner centered over the image view
    self.spinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
    self.spinner.style = NSProgressIndicatorStyleSpinning;
    self.spinner.indeterminate = YES;
    self.spinner.displayedWhenStopped = NO;

    [contentView addSubview:urlLabel];
    [contentView addSubview:self.urlField];
    [contentView addSubview:separator];
    [contentView addSubview:self.imageView];
    [contentView addSubview:self.spinner];

    [NSLayoutConstraint activateConstraints:@[
        // Top row: Label + URL text field
        [urlLabel.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:16.0],
        [urlLabel.centerYAnchor constraintEqualToAnchor:self.urlField.centerYAnchor],

        [self.urlField.leadingAnchor constraintEqualToAnchor:urlLabel.trailingAnchor constant:8.0],
        [self.urlField.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-16.0],
        [self.urlField.topAnchor constraintEqualToAnchor:contentView.topAnchor constant:12.0],

        // Separator line
        [separator.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor],
        [separator.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor],
        [separator.topAnchor constraintEqualToAnchor:self.urlField.bottomAnchor constant:12.0],

        // Image view fills remaining area
        [self.imageView.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:12.0],
        [self.imageView.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-12.0],
        [self.imageView.topAnchor constraintEqualToAnchor:separator.bottomAnchor constant:12.0],
        [self.imageView.bottomAnchor constraintEqualToAnchor:contentView.bottomAnchor constant:-12.0],

        // Spinner centered over image view
        [self.spinner.centerXAnchor constraintEqualToAnchor:self.imageView.centerXAnchor],
        [self.spinner.centerYAnchor constraintEqualToAnchor:self.imageView.centerYAnchor],
    ]];

    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:self.urlField];

    [NSApp activateIgnoringOtherApps:YES];
}

- (void)loadImageFromField:(NSTextField *)sender {
    NSString *raw = [sender.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (raw.length == 0) {
        return;
    }

    NSURL *url = [NSURL URLWithString:raw];
    if (!url || !url.scheme) {
        return;
    }

    [self.currentTask cancel];
    self.imageView.image = nil;
    [self.spinner startAnimation:nil];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:url
                                                             completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)response;
        /* replaced by a newer load, which has the spinner now */
        if (error.code == NSURLErrorCancelled) {
            return;
        }
        NSImage *loadedImage = (!error && data) ? [[NSImage alloc] initWithData:data] : nil;

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            [strongSelf.spinner stopAnimation:nil];
            strongSelf.imageView.image = loadedImage;
        });
    }];

    self.currentTask = task;
    [task resume];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

@end

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;

    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];

        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;

        [app run];
    }

    return 0;
}
