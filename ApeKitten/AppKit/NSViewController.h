/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSVIEWCONTROLLER_H
#define APEKITTEN_APPKIT_NSVIEWCONTROLLER_H

#import <AppKit/NSEvent.h>
#import <AppKit/NSView.h>
#import <AppKit/NSWindow.h>

NS_ASSUME_NONNULL_BEGIN

@interface NSViewController : NSResponder

@property (nonatomic, strong) NSView *view;
@property (nonatomic, readonly, getter=isViewLoaded) BOOL viewLoaded;
@property (nullable, nonatomic, copy) NSString *title;
/* The size a popover takes for this content, when its contentSize is not given; a change resizes it */
@property NSSize preferredContentSize;
@property (nonatomic, readonly, copy) NSArray<NSViewController *> *childViewControllers NS_SWIFT_NAME(children);
@property (nonatomic, readonly, weak) NSViewController *parentViewController;

- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (void)loadView;
- (void)viewDidLoad;
- (void)viewDidLayout;
/* (sent when the view can be seen or no longer: in a shown window which is not minimized, or in a popover) */
- (void)viewWillAppear;
- (void)viewDidAppear;
- (void)viewWillDisappear;
- (void)viewDidDisappear;
- (void)addChildViewController:(NSViewController *)childViewController NS_SWIFT_NAME(addChild(_:));
- (void)removeFromParentViewController NS_SWIFT_NAME(removeFromParent());

@end

@interface NSWindowController : NSResponder

@property (nullable, nonatomic, strong) NSWindow *window;
@property (nullable, nonatomic, strong) NSViewController *contentViewController;
@property (nonatomic, copy) NSString *windowFrameAutosaveName;
/* YES at first, as in AppKit: a window which -loadWindow made is first shown by -showWindow: a step down and to the right
   of the one before it. Not one with a saved frame (AppKit moves that too), and not one with -crCentersWhenFirstShown. */
@property (nonatomic, assign) BOOL shouldCascadeWindows;
@property (nonatomic, readonly, getter=isWindowLoaded) BOOL windowLoaded;

- (instancetype)initWithWindow:(nullable NSWindow *)window NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithWindowNibName:(NSString *)windowNibName;
/// Subclasses override this to create the window; called lazily the first time `window` is requested and nil.
- (void)loadWindow;
- (void)windowDidLoad;
- (void)showWindow:(nullable id)sender;
- (void)close;
- (void)dismissController:(nullable id)sender NS_SWIFT_NAME(dismissController(_:));

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSVIEWCONTROLLER_H */
