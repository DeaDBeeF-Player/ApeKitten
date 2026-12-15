#ifndef CRIOLLO_APPKIT_NSVIEWCONTROLLER_H
#define CRIOLLO_APPKIT_NSVIEWCONTROLLER_H

#import <AppKit/NSEvent.h>
#import <AppKit/NSView.h>
#import <AppKit/NSWindow.h>

@interface NSViewController : NSResponder

@property (nonatomic, strong) NSView *view;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, readonly, copy) NSArray<NSViewController *> *childViewControllers;
@property (nonatomic, readonly, weak) NSViewController *parentViewController;

- (void)loadView;
- (void)viewDidLoad;
- (void)addChildViewController:(NSViewController *)childViewController;
- (void)removeFromParentViewController;

@end

@interface NSWindowController : NSResponder

@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSViewController *contentViewController;
@property (nonatomic, copy) NSString *windowFrameAutosaveName;

- (instancetype)initWithWindow:(NSWindow *)window;
- (instancetype)initWithWindowNibName:(NSString *)windowNibName;
- (void)windowDidLoad;
- (void)showWindow:(id)sender;
- (void)close;

@end

#endif /* CRIOLLO_APPKIT_NSVIEWCONTROLLER_H */
