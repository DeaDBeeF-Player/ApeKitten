#ifndef CRIOLLO_APPKIT_NSMENU_H
#define CRIOLLO_APPKIT_NSMENU_H

#import <Foundation/Foundation.h>
#import <AppKit/NSButton.h>

@class NSMenu;
@class NSEvent;
@class NSView;

@protocol NSMenuDelegate <NSObject>
@optional
- (void)menuNeedsUpdate:(NSMenu *)menu;
- (void)menuWillOpen:(NSMenu *)menu;
- (void)menuDidClose:(NSMenu *)menu;
@end

@interface NSMenuItem : NSObject

@property (nonatomic, copy) NSString *title;
@property (nonatomic, weak) id target;
@property (nonatomic, assign) SEL action;
@property (nonatomic, copy) NSString *keyEquivalent;
@property (nonatomic, assign) NSControlStateValue state;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, strong) NSMenu *submenu;
@property (nonatomic, strong) id representedObject;
@property (readonly, getter=isSeparatorItem) BOOL separatorItem;

+ (NSMenuItem *)separatorItem;
- (instancetype)initWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode;

@end

@interface NSMenu : NSObject

@property (nonatomic, copy) NSString *title;
@property (nonatomic, weak) id<NSMenuDelegate> delegate;
@property (readonly, copy) NSArray<NSMenuItem *> *itemArray;

- (instancetype)initWithTitle:(NSString *)title;
- (void)addItem:(NSMenuItem *)newItem;
- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode;
- (void)insertItem:(NSMenuItem *)newItem atIndex:(NSInteger)index;
- (void)removeAllItems;
- (NSInteger)numberOfItems;
- (NSMenuItem *)itemAtIndex:(NSInteger)index;

+ (void)popUpContextMenu:(NSMenu *)menu withEvent:(NSEvent *)event forView:(NSView *)view;

@end

#endif /* CRIOLLO_APPKIT_NSMENU_H */
