#ifndef CRIOLLO_APPKIT_NSWINDOW_H
#define CRIOLLO_APPKIT_NSWINDOW_H

#import <Foundation/Foundation.h>
#import <AppKit/NSView.h>

typedef NSUInteger NSWindowStyleMask;

enum {
    NSWindowStyleMaskBorderless = 0,
    NSWindowStyleMaskTitled = 1 << 0,
    NSWindowStyleMaskClosable = 1 << 1,
    NSWindowStyleMaskMiniaturizable = 1 << 2,
    NSWindowStyleMaskResizable = 1 << 3
};

typedef NS_ENUM(NSUInteger, NSBackingStoreType) {
    NSBackingStoreRetained = 0,
    NSBackingStoreNonretained = 1,
    NSBackingStoreBuffered = 2
};

@class NSToolbar;

@interface NSWindow : NSObject

@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSView *contentView;
@property (nonatomic, strong) NSToolbar *toolbar;
@property (nonatomic, assign) NSSize minSize;

- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag;
- (void)center;
- (void)makeKeyAndOrderFront:(id)sender;
- (BOOL)makeFirstResponder:(NSView *)responder;
- (void)close;

@end

#endif /* CRIOLLO_APPKIT_NSWINDOW_H */
