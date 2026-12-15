#ifndef CRIOLLO_APPKIT_NSCOLOR_H
#define CRIOLLO_APPKIT_NSCOLOR_H

#import <Foundation/Foundation.h>

@interface NSColor : NSObject

@property (readonly) CGFloat redComponent;
@property (readonly) CGFloat greenComponent;
@property (readonly) CGFloat blueComponent;
@property (readonly) CGFloat alphaComponent;
@property (readonly) CGColorRef CGColor;

+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;

+ (NSColor *)blackColor;
+ (NSColor *)whiteColor;
+ (NSColor *)clearColor;
+ (NSColor *)grayColor;
+ (NSColor *)lightGrayColor;
+ (NSColor *)darkGrayColor;
+ (NSColor *)redColor;
+ (NSColor *)greenColor;
+ (NSColor *)blueColor;

+ (NSColor *)labelColor;
+ (NSColor *)secondaryLabelColor;
+ (NSColor *)controlBackgroundColor;
+ (NSColor *)windowBackgroundColor;
+ (NSColor *)selectedContentBackgroundColor;
+ (NSColor *)separatorColor;
+ (NSColor *)controlTextColor;
+ (NSColor *)alternateSelectedControlTextColor;

- (void)setFill;
- (void)setStroke;
- (void)set;

@end

#endif /* CRIOLLO_APPKIT_NSCOLOR_H */
