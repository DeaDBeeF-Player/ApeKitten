/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSVIEWCONTROLLER_H
#define APEKITTEN_APPKIT_NSVIEWCONTROLLER_H

#import <AppKit/NSEvent.h>
#import <AppKit/NSView.h>
#import <AppKit/NSWindow.h>

@interface NSViewController : NSResponder

@property (nonatomic, strong) NSView *view;
@property (nonatomic, readonly, getter=isViewLoaded) BOOL viewLoaded;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, readonly, copy) NSArray<NSViewController *> *childViewControllers;
@property (nonatomic, readonly, weak) NSViewController *parentViewController;

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil;
- (instancetype)initWithCoder:(NSCoder *)coder;
- (void)loadView;
- (void)viewDidLoad;
- (void)viewDidLayout;
- (void)viewDidAppear;
- (void)viewDidDisappear;
- (void)addChildViewController:(NSViewController *)childViewController;
- (void)removeFromParentViewController;

@end

@interface NSWindowController : NSResponder

@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSViewController *contentViewController;
@property (nonatomic, copy) NSString *windowFrameAutosaveName;
@property (nonatomic, assign) BOOL shouldCascadeWindows;
@property (nonatomic, readonly, getter=isWindowLoaded) BOOL windowLoaded;

- (instancetype)initWithWindow:(NSWindow *)window;
- (instancetype)initWithWindowNibName:(NSString *)windowNibName;
/// Subclasses override this to create the window; called lazily the first time `window` is requested and nil.
- (void)loadWindow;
- (void)windowDidLoad;
- (void)showWindow:(id)sender;
- (void)close;
- (void)dismissController:(id)sender;

@end

#endif /* APEKITTEN_APPKIT_NSVIEWCONTROLLER_H */
