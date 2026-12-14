#ifndef CRIOLLO_APPKIT_NSCOLOR_H
#define CRIOLLO_APPKIT_NSCOLOR_H

#import <Foundation/Foundation.h>

@interface NSColor : NSObject

@property (readonly) CGFloat redComponent;
@property (readonly) CGFloat greenComponent;
@property (readonly) CGFloat blueComponent;
@property (readonly) CGFloat alphaComponent;

+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;

- (void)setFill;
- (void)setStroke;
- (void)set;

@end

#endif /* CRIOLLO_APPKIT_NSCOLOR_H */
