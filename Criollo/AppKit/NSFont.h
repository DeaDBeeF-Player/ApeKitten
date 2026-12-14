#ifndef CRIOLLO_APPKIT_NSFONT_H
#define CRIOLLO_APPKIT_NSFONT_H

#import <Foundation/Foundation.h>

@interface NSFont : NSObject

@property (readonly, copy) NSString *fontName;
@property (readonly) CGFloat pointSize;
@property (readonly, getter=isBold) BOOL bold;

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize;
+ (CGFloat)systemFontSize;
+ (CGFloat)smallSystemFontSize;

@end

#endif /* CRIOLLO_APPKIT_NSFONT_H */
