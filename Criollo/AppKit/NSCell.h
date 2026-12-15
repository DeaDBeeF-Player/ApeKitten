#ifndef CRIOLLO_APPKIT_NSCELL_H
#define CRIOLLO_APPKIT_NSCELL_H

#import <Foundation/Foundation.h>

@class NSFont;

@interface NSCell : NSObject
@property (nonatomic, assign, getter=isScrollable) BOOL scrollable;
@property (nonatomic, assign) BOOL wraps;
@property (nonatomic, assign) BOOL sendsActionOnEndEditing;
@property (nonatomic, assign) NSUInteger lineBreakMode;
@property (nonatomic, assign) BOOL truncatesLastVisibleLine;
@property (nonatomic, assign) NSUInteger controlSize;
@property (nonatomic, strong) NSFont *font;
@property (nonatomic, strong) NSFormatter *formatter;
@property (nonatomic, assign) BOOL usesSingleLineMode;
@end

#endif /* CRIOLLO_APPKIT_NSCELL_H */
