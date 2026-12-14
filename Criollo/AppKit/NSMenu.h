#ifndef CRIOLLO_APPKIT_NSMENU_H
#define CRIOLLO_APPKIT_NSMENU_H

#import <Foundation/Foundation.h>

@class NSMenu;

@interface NSMenuItem : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) SEL action;
@property (nonatomic, copy) NSString *keyEquivalent;
@property (nonatomic, strong) NSMenu *submenu;
@end

@interface NSMenu : NSObject
@property (nonatomic, copy) NSString *title;
- (instancetype)initWithTitle:(NSString *)title;
- (void)addItem:(NSMenuItem *)newItem;
- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode;
@end

#endif /* CRIOLLO_APPKIT_NSMENU_H */
